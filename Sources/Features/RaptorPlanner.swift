import Foundation
import CoreLocation

/// Round-based public-transport search over the bundled timetable.
///
/// The old planner only looked at direct rides and one-transfer journeys that
/// change at the exact same stop. That works when you start at a station, but a
/// normal door-to-door search needs up to two transfers and short walking
/// transfers between nearby stops. This is a compact RAPTOR-style search:
///
///   round 0  walk from the origin to every nearby stop
///   round 1  board any line, ride to any downstream stop
///   round 2  transfer (on foot if needed) and board a second line
///   round 3  transfer again and board a third line
///
/// It keeps the earliest arrival per stop and round, so cross-town itineraries
/// that Google Maps would find are found here too, while the existing direct
/// and one-transfer planner still supplies alternative lines.
enum RaptorPlanner {
    /// Three rides = two transfers. Enough for almost every trip inside Naples.
    static let maxRides = 3

    /// A transfer is allowed between stops this far apart, e.g. opposite sides
    /// of the same road or a metro entrance and its bus stops.
    static let transferWalkRadius: CLLocationDistance = 350
    static let maxTransferWalks = 16

    // MARK: - Labels

    private final class Label {
        let stopIndex: Int
        /// Seconds since midnight, already including any walking/transfer time.
        let arrival: Int
        let rides: Int
        let predecessor: Predecessor?

        init(stopIndex: Int, arrival: Int, rides: Int, predecessor: Predecessor?) {
            self.stopIndex = stopIndex
            self.arrival = arrival
            self.rides = rides
            self.predecessor = predecessor
        }
    }

    private enum Predecessor {
        case origin(distance: CLLocationDistance, minutes: Int)
        case walk(from: Label, minutes: Int)
        case ride(
            trip: TripSchedule,
            boardPosition: Int,
            alightPosition: Int,
            previous: Label
        )
    }

    // MARK: - Search

    static func plan(
        store: TransitStore,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        destinationName: String,
        originAccess: [(index: Int, distance: CLLocationDistance)],
        destinationAccess: [(index: Int, distance: CLLocationDistance)],
        seconds: Int,
        mask: Int,
        now: Date
    ) -> [TransitJourney] {
        guard !originAccess.isEmpty, !destinationAccess.isEmpty else { return [] }

        let destinationDistances = Dictionary(
            uniqueKeysWithValues: destinationAccess.map { ($0.index, $0.distance) }
        )
        let maxWait = TransitJourneyPlanner.maxWaitMinutes * 60
        let latestArrival = seconds + TransitJourneyPlanner.maxTotalMinutes * 60

        // Round 0: walk from the origin to nearby stops.
        var ready = [Label?](repeating: nil, count: store.stops.count)
        for (stopIndex, distance) in originAccess {
            let minutes = TransitJourneyPlanner.walkingMinutes(distance)
            let arrival = seconds + minutes * 60
            guard arrival <= latestArrival else { continue }
            let label = Label(
                stopIndex: stopIndex,
                arrival: arrival,
                rides: 0,
                predecessor: .origin(distance: distance, minutes: minutes)
            )
            if ready[stopIndex].map({ arrival < $0.arrival }) ?? true {
                ready[stopIndex] = label
            }
        }

        var destinations: [Int: (label: Label, egress: CLLocationDistance)] = [:]
        var transferCache: [Int: [(index: Int, distance: CLLocationDistance)]] = [:]

        for rideCount in 1...maxRides {
            var arrived = [Label?](repeating: nil, count: store.stops.count)
            var touched = Set<Int>()

            // Every trip that can be boarded must call at a stop that is ready
            // in this round. Looking those up in the stop-to-trips index is much
            // cheaper than walking all 22,000 trips three times.
            var candidateTripIndices = Set<Int>()
            for (stopIndex, label) in ready.enumerated() where label != nil {
                for tripIndex in store.tripIndices(serving: stopIndex) {
                    candidateTripIndices.insert(tripIndex)
                }
            }

            for tripIndex in candidateTripIndices.sorted() {
                let trip = store.trips[tripIndex]
                guard trip.dayMask & mask != 0,
                      trip.endTime >= seconds,
                      trip.startTime <= latestArrival else { continue }

                var boardPosition: Int?
                var boardLabel: Label?

                for (position, entry) in trip.stops.enumerated() {
                    // Ride to this stop using the latest feasible boarding stop
                    // seen so far. Staying on the same vehicle longer is free,
                    // so boarding later only shortens the wait.
                    if let boardPosition, let boardLabel, position > boardPosition {
                        // Reject feed artefacts where several stops are packed
                        // into a few seconds (seen on after-midnight runs).
                        let boardTime = trip.stops[boardPosition].arrival
                        let stopGap = position - boardPosition
                        if entry.arrival - boardTime >= 20 * stopGap,
                           arrived[entry.stopIndex].map({ entry.arrival < $0.arrival }) ?? true {
                            arrived[entry.stopIndex] = Label(
                                stopIndex: entry.stopIndex,
                                arrival: entry.arrival,
                                rides: rideCount,
                                predecessor: .ride(
                                    trip: trip,
                                    boardPosition: boardPosition,
                                    alightPosition: position,
                                    previous: boardLabel
                                )
                            )
                            touched.insert(entry.stopIndex)
                        }
                    }

                    // Can we board this trip at this stop?
                    guard let label = ready[entry.stopIndex] else { continue }
                    let wait = entry.arrival - label.arrival
                    guard wait >= 0, wait <= maxWait else { continue }
                    boardPosition = position
                    boardLabel = label
                }
            }

            guard !touched.isEmpty else { break }

            // Remember the best door-to-door options for this ride count.
            for stopIndex in touched {
                guard let label = arrived[stopIndex],
                      let egress = destinationDistances[stopIndex] else { continue }
                let egressMinutes = TransitJourneyPlanner.walkingMinutes(egress)
                let finalArrival = label.arrival + egressMinutes * 60
                guard finalArrival <= latestArrival else { continue }

                if let existing = destinations[stopIndex],
                   existing.label.arrival + TransitJourneyPlanner.walkingMinutes(existing.egress) * 60
                    <= finalArrival {
                    continue
                }
                destinations[stopIndex] = (label, egress)
            }

            guard rideCount < maxRides else { break }

            // Prepare the next round: time to transfer at the same stop, plus
            // short walks to nearby stops so metro/bus interchanges work.
            var next = [Label?](repeating: nil, count: store.stops.count)
            for stopIndex in touched {
                guard let label = arrived[stopIndex] else { continue }
                let readyArrival = label.arrival + TransitJourneyPlanner.transferBuffer
                guard readyArrival <= latestArrival else { continue }

                if next[stopIndex].map({ readyArrival < $0.arrival }) ?? true {
                    next[stopIndex] = Label(
                        stopIndex: stopIndex,
                        arrival: readyArrival,
                        rides: rideCount,
                        predecessor: label.predecessor
                    )
                }

                for neighbour in transferNeighbours(
                    store: store,
                    stopIndex: stopIndex,
                    cache: &transferCache
                ) {
                    let minutes = TransitJourneyPlanner.walkingMinutes(neighbour.distance)
                    let arrival = readyArrival + minutes * 60
                    guard arrival <= latestArrival else { continue }
                    if next[neighbour.index].map({ arrival < $0.arrival }) ?? true {
                        next[neighbour.index] = Label(
                            stopIndex: neighbour.index,
                            arrival: arrival,
                            rides: rideCount,
                            predecessor: .walk(from: label, minutes: minutes)
                        )
                    }
                }
            }
            ready = next
        }

        return destinations.values
            .compactMap { entry in
                makeJourney(
                    label: entry.label,
                    egressDistance: entry.egress,
                    origin: origin,
                    destination: destination,
                    destinationName: destinationName,
                    store: store,
                    seconds: seconds,
                    now: now
                )
            }
            .sorted { $0.totalMinutes < $1.totalMinutes }
    }

    // MARK: - Walking transfers

    private static func transferNeighbours(
        store: TransitStore,
        stopIndex: Int,
        cache: inout [Int: [(index: Int, distance: CLLocationDistance)]]
    ) -> [(index: Int, distance: CLLocationDistance)] {
        if let cached = cache[stopIndex] { return cached }
        guard let stop = store.stop(at: stopIndex) else { return [] }

        // The store keeps a coarse spatial grid, so a transfer lookup only
        // visits the few cells around the stop instead of all 2,374 stops.
        let capped = store
            .stops(near: stop.coordinate, within: transferWalkRadius)
            .filter { $0.index != stopIndex }
            .prefix(maxTransferWalks)
            .map { (index: $0.index, distance: $0.distance) }
        cache[stopIndex] = capped
        return capped
    }

    // MARK: - Journey reconstruction

    private static func makeJourney(
        label: Label,
        egressDistance: CLLocationDistance,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        destinationName: String,
        store: TransitStore,
        seconds: Int,
        now: Date
    ) -> TransitJourney? {
        var legs = buildLegs(
            label,
            origin: origin,
            store: store,
            now: now
        )
        guard legs.contains(where: { $0.kind == .ride }) else {
            return nil
        }

        let egressMinutes = TransitJourneyPlanner.walkingMinutes(egressDistance)
        let stop = store.stop(at: label.stopIndex)
        let finalArrival = label.arrival + egressMinutes * 60
        legs.append(.walk(
            id: "raptor-exit-\(label.stopIndex)",
            from: stop?.coordinate ?? destination,
            to: destination,
            minutes: egressMinutes,
            title: egressMinutes == 0 ? "You have arrived" : "Walk to destination",
            targetName: destinationName
        ))

        let totalMinutes = max(1, Int((Double(finalArrival - seconds) / 60).rounded()))
        let rideCount = legs.filter { $0.kind == .ride }.count
        guard rideCount > 0 else { return nil }
        let walkMinutes = legs
            .filter { $0.kind == .walk && !$0.title.hasPrefix("Transfer at") }
            .reduce(0) { $0 + $1.minutes }
        let rideMinutes = legs.filter { $0.kind == .ride }.reduce(0) { $0 + $1.minutes }
        let waitMinutes = max(0, totalMinutes - walkMinutes - rideMinutes)
        let lineKey = legs
            .filter { $0.kind == .ride }
            .map { "\($0.routeIndex ?? -1)-\($0.direction ?? -1)" }
            .joined(separator: "|")
        let transfers = legs
            .filter { $0.kind == .ride }
            .dropFirst()
            .compactMap { leg -> (String, String)? in
                guard let route = leg.routeShortName,
                      let stopIndex = leg.boardingStopIndex,
                      let stop = store.stop(at: stopIndex) else { return nil }
                return (route, stop.name)
            }

        return TransitJourney(
            id: "raptor-\(label.rides)-\(label.stopIndex)-\(finalArrival)-\(lineKey)",
            legs: legs,
            departure: now,
            arrival: now.addingTimeInterval(TimeInterval(totalMinutes * 60)),
            totalMinutes: totalMinutes,
            walkMinutes: walkMinutes,
            waitMinutes: waitMinutes,
            transferCount: rideCount - 1,
            transfers: transfers
        )
    }

    private static func isWalkingLabel(_ label: Label) -> Bool {
        if case .walk = label.predecessor { return true }
        return false
    }

    private static func headsign(
        for trip: TripSchedule,
        store: TransitStore,
        route: TransitRoute?
    ) -> String {
        if !trip.headsign.isEmpty,
           trip.headsign.caseInsensitiveCompare(route?.longName ?? "") != .orderedSame,
           trip.headsign.caseInsensitiveCompare(route?.shortName ?? "") != .orderedSame {
            return trip.headsign
        }
        return store.directions(for: trip.routeIndex)
            .first { $0.direction == trip.direction }?
            .headsign ?? route?.longName ?? ""
    }

    private static func buildLegs(
        _ label: Label,
        origin: CLLocationCoordinate2D,
        store: TransitStore,
        now: Date
    ) -> [TransitJourneyLeg] {
        guard let predecessor = label.predecessor else { return [] }

        switch predecessor {
        case let .origin(_, minutes):
            guard let stop = store.stop(at: label.stopIndex) else { return [] }
            return [.walk(
                id: "raptor-access-\(label.stopIndex)",
                from: origin,
                to: stop.coordinate,
                minutes: minutes,
                title: "Walk to \(stop.name)",
                targetName: stop.name
            )]

        case let .walk(from, minutes):
            guard let stop = store.stop(at: label.stopIndex),
                  let previousStop = store.stop(at: from.stopIndex) else { return [] }
            var legs = buildLegs(from, origin: origin, store: store, now: now)
            legs.append(.walk(
                id: "raptor-walk-\(from.stopIndex)-\(label.stopIndex)",
                from: previousStop.coordinate,
                to: stop.coordinate,
                minutes: minutes,
                title: "Walk to \(stop.name)",
                targetName: stop.name
            ))
            return legs

        case let .ride(trip, boardPosition, alightPosition, previous):
            var legs = buildLegs(previous, origin: origin, store: store, now: now)
            let board = trip.stops[boardPosition]
            let alight = trip.stops[alightPosition]
            guard let boardStop = store.stop(at: board.stopIndex) else { return legs }
            let route = store.route(at: trip.routeIndex)
            let routeName = route?.shortName ?? "?"

            if previous.rides > 0, previous.stopIndex == board.stopIndex,
               !isWalkingLabel(previous) {
                legs.append(.walk(
                    id: "raptor-transfer-\(trip.id)-\(boardPosition)",
                    from: boardStop.coordinate,
                    to: boardStop.coordinate,
                    minutes: max(1, TransitJourneyPlanner.transferBuffer / 60),
                    title: "Transfer at \(boardStop.name)",
                    detail: "Wait for \(routeName)"
                ))
            }

            legs.append(.ride(
                id: "raptor-ride-\(trip.id)-\(boardPosition)-\(alightPosition)",
                routeIndex: trip.routeIndex,
                direction: trip.direction,
                boardingStopIndex: board.stopIndex,
                alightingStopIndex: alight.stopIndex,
                departure: TransitClock.date(secondsSinceMidnight: board.arrival, on: now),
                arrival: TransitClock.date(secondsSinceMidnight: alight.arrival, on: now),
                minutes: max(1, (alight.arrival - board.arrival) / 60),
                stopCount: max(0, alightPosition - boardPosition),
                routeShortName: routeName,
                headsign: headsign(for: trip, store: store, route: route),
                mode: route?.mode ?? .bus,
                coordinates: store.segmentShape(
                    routeIndex: trip.routeIndex,
                    direction: trip.direction,
                    fromStopIndex: board.stopIndex,
                    toStopIndex: alight.stopIndex
                )
            ))
            return legs
        }
    }
}
