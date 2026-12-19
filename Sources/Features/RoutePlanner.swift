import Foundation
import CoreLocation
import MapKit

// MARK: - Car / walk / bike routing (MapKit)

/// Small actor cache around `MKDirections`. Re-opening the same destination
/// or toggling modes should not hit MapKit again within the cache window, and
/// two identical requests share one in-flight calculation.
actor MapKitRouteCache {
    static let shared = MapKitRouteCache()
    static let lifetime: TimeInterval = 10 * 60

    struct Key: Hashable, Sendable {
        let fromLatitude: Int
        let fromLongitude: Int
        let toLatitude: Int
        let toLongitude: Int
        let mode: String

        init(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D, mode: TravelMode) {
            fromLatitude = Int((origin.latitude * 10_000).rounded())
            fromLongitude = Int((origin.longitude * 10_000).rounded())
            toLatitude = Int((destination.latitude * 10_000).rounded())
            toLongitude = Int((destination.longitude * 10_000).rounded())
            self.mode = mode.rawValue
        }
    }

    private struct Entry {
        let plan: RoutePlan
        let storedAt: Date
    }

    private var cache: [Key: Entry] = [:]
    private var inFlight: [Key: Task<RoutePlan, Error>] = [:]
    private let now: @Sendable () -> Date
    private let lifetime: TimeInterval

    init(now: @escaping @Sendable () -> Date = Date.init, lifetime: TimeInterval = MapKitRouteCache.lifetime) {
        self.now = now
        self.lifetime = lifetime
    }

    func plan(for key: Key, compute: @escaping @Sendable () async throws -> RoutePlan) async throws -> RoutePlan {
        if let entry = cache[key], now().timeIntervalSince(entry.storedAt) < lifetime {
            return entry.plan
        }
        if let existing = inFlight[key] {
            return try await existing.value
        }
        let task = Task { try await compute() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let plan = try await task.value
        cache[key] = Entry(plan: plan, storedAt: now())
        return plan
    }

    func removeAll() {
        cache.removeAll()
    }
}

enum MapKitRouteProvider {
    enum RouteError: LocalizedError {
        case unsupportedMode
        case noRoute

        var errorDescription: String? {
            switch self {
            case .unsupportedMode: return "This travel mode is not supported by the map."
            case .noRoute: return "No route could be found."
            }
        }
    }

    static func plan(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        mode: TravelMode
    ) async throws -> RoutePlan {
        guard mode.mapKitType != nil else { throw RouteError.unsupportedMode }
        let key = MapKitRouteCache.Key(from: origin, to: destination, mode: mode)
        return try await MapKitRouteCache.shared.plan(for: key) {
            try await calculate(from: origin, to: destination, mode: mode)
        }
    }

    private static func calculate(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        mode: TravelMode
    ) async throws -> RoutePlan {
        guard let transportType = mode.mapKitType else { throw RouteError.unsupportedMode }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
        request.transportType = transportType
        request.requestsAlternateRoutes = false

        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { throw RouteError.noRoute }

        let coordinates = route.polyline.coordinates
        // MapKit has no cycling profile. Reuse the walking geometry but price it
        // at a normal city-bike speed (~15 km/h).
        let durationSeconds = mode == .cycling ? route.distance / 4.2 : route.expectedTravelTime
        let minutes = max(1, Int((durationSeconds / 60).rounded()))

        let steps = route.steps.enumerated().map { index, step in
            RouteStep(
                id: index,
                instruction: step.instructions.isEmpty ? "Continue" : step.instructions,
                distanceMeters: step.distance,
                symbol: symbol(for: step)
            )
        }

        return RoutePlan(
            id: "\(mode.rawValue)-\(coordinates.first?.latitude ?? 0)-\(coordinates.count)",
            mode: mode,
            distanceMeters: route.distance,
            durationMinutes: minutes,
            coordinates: coordinates,
            steps: steps,
            isEstimate: mode == .cycling
        )
    }

    private static func symbol(for step: MKRoute.Step) -> String {
        let text = step.instructions.lowercased()
        if text.contains("left") { return "arrow.turn.up.left" }
        if text.contains("right") { return "arrow.turn.up.right" }
        if text.contains("roundabout") { return "arrow.triangle.turn.up.right.circle" }
        if text.contains("merge") || text.contains("ramp") { return "arrow.merge" }
        if text.contains("arrive") || text.contains("destination") { return "flag.checkered" }
        return "arrow.up"
    }
}

extension MKPolyline {
    var coordinates: [CLLocationCoordinate2D] {
        guard pointCount > 0 else { return [] }
        var result = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&result, range: NSRange(location: 0, length: pointCount))
        return result.filter { CLLocationCoordinate2DIsValid($0) }
    }
}

// MARK: - Public-transport journey planner

/// Chooses the handful of boarding/alighting stops a door-to-door search tries.
/// The nearest five stops within about a kilometre are considered, regardless
/// of mode. If those five are all surface stops and a metro, rail or funicular
/// station entrance is within reach, the nearest station replaces the farthest
/// surface pick so a rail station is never hidden behind five bus stops.
enum AccessStopPolicy {
    static let maxWalkDistance: CLLocationDistance = 1_000
    static let maxStops = 5
    static let stationModes: Set<TransitMode> = [.metro, .rail, .funicular]

    static func candidates(
        store: TransitStore,
        near coordinate: CLLocationCoordinate2D,
        radius: CLLocationDistance,
        limit: Int = maxStops
    ) -> [(index: Int, distance: CLLocationDistance)] {
        guard limit > 0 else { return [] }
        let all = store.stops(near: coordinate, within: radius)
        guard all.count > limit else { return all }

        var nearest = Array(all.prefix(limit))
        if !nearest.contains(where: { isStation($0.index, in: store) }),
           let station = all.first(where: { isStation($0.index, in: store) }) {
            nearest.removeLast()
            nearest.append(station)
            nearest.sort {
                if $0.distance != $1.distance { return $0.distance < $1.distance }
                return $0.index < $1.index
            }
        }
        return nearest
    }

    static func isStation(_ stopIndex: Int, in store: TransitStore) -> Bool {
        guard store.routeIndicesByStop.indices.contains(stopIndex) else { return false }
        return store.routeIndicesByStop[stopIndex].contains { routeIndex in
            guard let mode = store.route(at: routeIndex)?.mode else { return false }
            return stationModes.contains(mode)
        }
    }
}

/// A direct walking option shown next to transit when the walk to the first
/// stop is long. It is never mixed into transit ranking; it is a clear,
/// honest alternative rather than a fake transit ride.
enum WalkOnlyAlternative {
    static func make(
        origin: CLLocationCoordinate2D,
        destination: RoutePlace,
        now: Date
    ) -> TransitJourney {
        let meters = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(
                latitude: destination.coordinate.latitude,
                longitude: destination.coordinate.longitude
            ))
        let minutes = max(1, TransitJourneyPlanner.walkingMinutes(meters))
        let leg = TransitJourneyLeg.walk(
            id: "walk-only-leg-\(destination.id)",
            from: origin,
            to: destination.coordinate,
            minutes: minutes,
            title: "Walk to \(destination.name)",
            targetName: destination.name
        )
        return TransitJourney(
            id: "walk-only-\(destination.id)",
            legs: [leg],
            departure: now,
            arrival: now.addingTimeInterval(TimeInterval(minutes * 60)),
            totalMinutes: minutes,
            walkMinutes: minutes,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
    }
}

enum TransitJourneyPlanner {
    static let maxAccessDistance: CLLocationDistance = AccessStopPolicy.maxWalkDistance
    static let maxAccessStops = AccessStopPolicy.maxStops
    static let transferBuffer: Int = 120

    /// A rider will not accept an itinerary that starts with an hour-long wait
    /// or drags on for hours. These caps also stop the planner from surfacing a
    /// night bus as a "next departure" in the middle of the day.
    static let maxWaitMinutes = 60
    static let maxTotalMinutes = 150

    private static let walkingMetresPerMinute: Double = 80

    static func plan(
        store: TransitStore,
        origin: CLLocationCoordinate2D,
        destination: RoutePlace,
        now: Date,
        decisions: DecisionLog? = nil,
        savedPlaces: [SavedPlace] = [],
        scorer: PreferenceScorer
    ) -> [TransitJourney] {
        let interval = AppLog.plannerSignposter.beginInterval("Transit plan")
        defer { AppLog.plannerSignposter.endInterval("Transit plan", interval) }
        let context = JourneyContext.make(
            now: now,
            origin: origin,
            destination: destination.coordinate,
            originCell: JourneyCell(coordinate: origin),
            destinationCell: JourneyCell(coordinate: destination.coordinate),
            store: store,
            savedPlaces: savedPlaces,
            decisions: decisions
        )
        // Start with the nearest five stops/stations within about 1 km. If
        // the door-to-door search finds nothing (a home on the edge of the
        // city, a stop served only by a distant interchange), retry with the
        // nearest five regardless of distance rather than saying "no public
        // transport" outright. A long opening walk stays in the list, marked
        // “Long walk”, next to a plain “Walk only” alternative.
        let attempts: [(radius: CLLocationDistance, limit: Int)] = [
            (AccessStopPolicy.maxWalkDistance, AccessStopPolicy.maxStops),
            (2_500, AccessStopPolicy.maxStops),
            (.greatestFiniteMagnitude, AccessStopPolicy.maxStops)
        ]

        for attempt in attempts {
            let originAccess = AccessStopPolicy.candidates(
                store: store,
                near: origin,
                radius: attempt.radius,
                limit: attempt.limit
            )
            let destinationAccess = AccessStopPolicy.candidates(
                store: store,
                near: destination.coordinate,
                radius: attempt.radius,
                limit: attempt.limit
            )
            guard !originAccess.isEmpty, !destinationAccess.isEmpty else { continue }

            let journeys = planOnce(
                store: store,
                origin: origin,
                destination: destination,
                originAccess: originAccess,
                destinationAccess: destinationAccess,
                now: now,
                context: context,
                decisions: decisions,
                scorer: scorer
            )
            if !journeys.isEmpty {
                return addingWalkOnlyIfNeeded(
                    journeys,
                    origin: origin,
                    destination: destination,
                    now: now
                )
            }
        }
        return []
    }

    /// When any offered transit option needs more than 15 minutes of walking
    /// to its first stop, the long-walk option stays visible and a direct
    /// “Walk only” alternative is appended once. Ranked transit order and all
    /// existing option identities are preserved.
    private static func addingWalkOnlyIfNeeded(
        _ journeys: [TransitJourney],
        origin: CLLocationCoordinate2D,
        destination: RoutePlace,
        now: Date
    ) -> [TransitJourney] {
        guard journeys.contains(where: { !$0.isWalkOnly && $0.isLongWalk }),
              !journeys.contains(where: \.isWalkOnly) else { return journeys }
        return journeys + [WalkOnlyAlternative.make(origin: origin, destination: destination, now: now)]
    }

    /// Off-main-actor entry point used by the UI. The planner is pure and the
    /// store is immutable after load, so `@concurrent` runs it on the generic
    /// executor without detaching an unstructured task.
    @concurrent
    static func planConcurrently(
        store: TransitStore,
        origin: CLLocationCoordinate2D,
        destination: RoutePlace,
        now: Date,
        decisions: DecisionLog? = nil,
        savedPlaces: [SavedPlace] = [],
        scorer: PreferenceScorer
    ) async -> [TransitJourney] {
        plan(
            store: store,
            origin: origin,
            destination: destination,
            now: now,
            decisions: decisions,
            savedPlaces: savedPlaces,
            scorer: scorer
        )
    }

    private static func planOnce(
        store: TransitStore,
        origin: CLLocationCoordinate2D,
        destination: RoutePlace,
        originAccess: [(index: Int, distance: CLLocationDistance)],
        destinationAccess: [(index: Int, distance: CLLocationDistance)],
        now: Date,
        context: JourneyContext,
        decisions: DecisionLog?,
        scorer: PreferenceScorer
    ) -> [TransitJourney] {
        let mask = TransitClock.dayMask(for: now)
        let seconds = TransitClock.secondsSinceMidnight(now)

        var journeys: [TransitJourney] = []
        journeys.append(contentsOf: directJourneys(
            store: store,
            origin: origin,
            destination: destination.coordinate,
            destinationName: destination.name,
            originAccess: originAccess,
            destinationAccess: destinationAccess,
            seconds: seconds,
            mask: mask,
            now: now
        ))
        journeys.append(contentsOf: transferJourneys(
            store: store,
            origin: origin,
            destination: destination.coordinate,
            destinationName: destination.name,
            originAccess: originAccess,
            destinationAccess: destinationAccess,
            seconds: seconds,
            mask: mask,
            now: now
        ))
        journeys.append(contentsOf: RaptorPlanner.plan(
            store: store,
            origin: origin,
            destination: destination.coordinate,
            destinationName: destination.name,
            originAccess: originAccess,
            destinationAccess: destinationAccess,
            seconds: seconds,
            mask: mask,
            now: now
        ))

        let deduped = deduplicated(journeys)
        let pruned = pruned(deduped)
        let sensible = SensibleRoutePolicy.filter(pruned, store: store)
        if ProcessInfo.processInfo.environment["DEBUG_PLAN"] == "1" {
            AppLog.planner.debug(
                "Access origin \(originAccess.count, privacy: .public) dest \(destinationAccess.count, privacy: .public), raw \(journeys.count, privacy: .public), deduped \(deduped.count, privacy: .public), pruned \(pruned.count, privacy: .public), sensible \(sensible.count, privacy: .public)"
            )
            for journey in sensible.prefix(8) {
                let lines = journey.rideLegs.map { $0.routeShortName ?? "?" }.joined(separator: "+")
                let legs = journey.legs.map { "\($0.kind.rawValue):\($0.minutes)" }.joined(separator: ",")
                AppLog.planner.debug(
                    "Journey \(lines, privacy: .private) \(journey.totalMinutes, privacy: .public) min, wait \(journey.waitMinutes, privacy: .public), walk \(journey.walkMinutes, privacy: .public), legs \(legs, privacy: .private)"
                )
            }
        }
        return rank(
            sensible,
            store: store,
            context: context,
            decisions: decisions,
            scorer: scorer
        )
    }

    /// Drops options that no rider would consider: departures almost an hour
    /// away or itineraries that take far longer than crossing the city. There
    /// is deliberately no "keep everything" fallback — a night bus six hours
    /// from now is worse than telling the rider that no sensible trip exists.
    private static func pruned(_ journeys: [TransitJourney]) -> [TransitJourney] {
        let sensible = journeys.filter { journey in
            journey.waitMinutes <= maxWaitMinutes
                && journey.totalMinutes <= maxTotalMinutes
                && journey.totalMinutes >= journey.walkMinutes
        }
        guard !sensible.isEmpty else { return [] }

        return sensible.filter { candidate in
            !sensible.contains { other in
                other.id != candidate.id
                    && other.transferCount < candidate.transferCount
                    && other.totalMinutes <= candidate.totalMinutes
            }
        }
    }

    // MARK: Direct

    private static func directJourneys(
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
        let destinationIndices = Set(destinationAccess.map(\.index))
        var best: [String: TransitJourney] = [:]

        for routeIndex in store.routes.indices {
            guard store.serviceMask(routeIndex: routeIndex) & mask != 0 else { continue }
            guard let route = store.route(at: routeIndex) else { continue }

            for direction in store.directions(for: routeIndex) {
                guard direction.stopIndices.contains(where: destinationIndices.contains) else { continue }

                var positionByStop: [Int: Int] = [:]
                for (position, stopIndex) in direction.stopIndices.enumerated() where positionByStop[stopIndex] == nil {
                    positionByStop[stopIndex] = position
                }

                var bestOption: (journey: TransitJourney, minutes: Int)?

                for alight in destinationAccess {
                    guard let alightPosition = positionByStop[alight.index] else { continue }

                    // Every nearby boarding stop before the alighting stop. The
                    // nearest stop is not always served by the next full trip
                    // (short-turn variants are common in Naples), so try the
                    // candidates and keep the earliest arrival.
                    let boardingCandidates = originAccess.filter { entry in
                        guard let position = positionByStop[entry.index] else { return false }
                        return position < alightPosition
                    }
                    guard !boardingCandidates.isEmpty else { continue }

                    var bestPick: (
                        boarding: (index: Int, distance: CLLocationDistance),
                        ride: ScheduledRide,
                        minutes: Int
                    )?

                    for boarding in boardingCandidates {
                        let walkToBoarding = walkingMinutes(boarding.distance)
                        guard let ride = store.nextRide(
                            routeIndex: routeIndex,
                            direction: direction.direction,
                            boardingStopIndex: boarding.index,
                            alightingStopIndex: alight.index,
                            after: seconds + walkToBoarding * 60,
                            mask: mask,
                            maxWait: maxWaitMinutes * 60
                        ) else { continue }

                        let walkFromAlighting = walkingMinutes(alight.distance)
                        let totalMinutes = max(
                            1,
                            Int((Double(ride.alighting.arrival - seconds) / 60).rounded()) + walkFromAlighting
                        )
                        guard totalMinutes <= maxTotalMinutes else { continue }

                        if bestPick.map({ totalMinutes < $0.minutes }) ?? true {
                            bestPick = (boarding, ride, totalMinutes)
                        }
                    }

                    guard let pick = bestPick else { continue }

                    let ride = pick.ride
                    let boarding = pick.boarding
                    let walkToBoarding = walkingMinutes(boarding.distance)
                    let rideMinutes = max(1, (ride.alighting.arrival - ride.boarding.arrival) / 60)
                    let departure = TransitClock.date(secondsSinceMidnight: ride.boarding.arrival, on: now)
                    let arrival = TransitClock.date(secondsSinceMidnight: ride.alighting.arrival, on: now)
                    let walkFromAlighting = walkingMinutes(alight.distance)
                    let totalMinutes = pick.minutes
                    let waitMinutes = max(
                        0,
                        Int((Double(ride.boarding.arrival - seconds) / 60).rounded())
                    )

                    let boardStop = store.stop(at: boarding.index)
                    let alightStop = store.stop(at: alight.index)
                    let walkLeg = TransitJourneyLeg.walk(
                        id: "walk-\(routeIndex)-\(direction.direction)-to",
                        from: origin,
                        to: boardStop?.coordinate ?? origin,
                        minutes: walkToBoarding,
                        title: "Walk to \(boardStop?.name ?? "the stop")",
                        targetName: boardStop?.name
                    )
                    let rideLeg = TransitJourneyLeg.ride(
                        id: "ride-\(routeIndex)-\(direction.direction)-\(ride.trip.id)",
                        routeIndex: routeIndex,
                        direction: direction.direction,
                        boardingStopIndex: boarding.index,
                        alightingStopIndex: alight.index,
                        departure: departure,
                        arrival: arrival,
                        minutes: rideMinutes,
                        stopCount: max(0, ride.alightingPosition - ride.boardingPosition),
                        routeShortName: route.shortName,
                        headsign: direction.headsign,
                        mode: route.mode,
                        coordinates: store.segmentShape(
                            routeIndex: routeIndex,
                            direction: direction.direction,
                            fromStopIndex: boarding.index,
                            toStopIndex: alight.index
                        )
                    )
                    let exitLeg = TransitJourneyLeg.walk(
                        id: "walk-\(routeIndex)-\(direction.direction)-from",
                        from: alightStop?.coordinate ?? destination,
                        to: destination,
                        minutes: walkFromAlighting,
                        title: walkFromAlighting == 0 ? "You have arrived" : "Walk to destination",
                        targetName: destinationName
                    )

                    let journey = TransitJourney(
                        id: "direct-\(routeIndex)-\(direction.direction)-\(ride.trip.id)",
                        legs: [walkLeg, rideLeg, exitLeg],
                        // Door-to-door window: leave now, arrive after the ride
                        // and the final walk.
                        departure: now,
                        arrival: now.addingTimeInterval(TimeInterval(totalMinutes * 60)),
                        totalMinutes: totalMinutes,
                        walkMinutes: walkToBoarding + walkFromAlighting,
                        waitMinutes: waitMinutes,
                        transferCount: 0,
                        transfers: []
                    )

                    if bestOption.map({ totalMinutes < $0.minutes }) ?? true {
                        bestOption = (journey, totalMinutes)
                    }
                }

                guard let option = bestOption else { continue }
                let key = "\(routeIndex)-\(direction.direction)"
                if let existing = best[key], existing.totalMinutes <= option.journey.totalMinutes { continue }
                best[key] = option.journey
            }
        }

        return Array(best.values)
    }

    // MARK: One transfer

    private struct AccessBoarding {
        let stopIndex: Int
        let position: Int
        let distance: CLLocationDistance
    }

    private struct AccessAlighting {
        let stopIndex: Int
        let position: Int
        let distance: CLLocationDistance
    }

    private struct DirectionAccess {
        let routeIndex: Int
        let direction: RouteDirection
        let boards: [AccessBoarding]
        let alights: [AccessAlighting]
        var bestDistance: CLLocationDistance {
            min(boards.map(\.distance).min() ?? .greatestFiniteMagnitude, alights.map(\.distance).min() ?? .greatestFiniteMagnitude)
        }
    }

    private static func transferJourneys(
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
        let originDistances = Dictionary(uniqueKeysWithValues: originAccess.map { ($0.index, $0.distance) })
        let destinationDistances = Dictionary(uniqueKeysWithValues: destinationAccess.map { ($0.index, $0.distance) })

        var originDirections: [DirectionAccess] = []
        var destinationDirections: [DirectionAccess] = []

        for routeIndex in store.routes.indices {
            guard store.serviceMask(routeIndex: routeIndex) & mask != 0 else { continue }

            for direction in store.directions(for: routeIndex) {
                var boards: [AccessBoarding] = []
                var alights: [AccessAlighting] = []
                for (position, stopIndex) in direction.stopIndices.enumerated() {
                    if let distance = originDistances[stopIndex] {
                        boards.append(AccessBoarding(stopIndex: stopIndex, position: position, distance: distance))
                    }
                    if let distance = destinationDistances[stopIndex] {
                        alights.append(AccessAlighting(stopIndex: stopIndex, position: position, distance: distance))
                    }
                }
                if !boards.isEmpty {
                    originDirections.append(DirectionAccess(routeIndex: routeIndex, direction: direction, boards: boards, alights: alights))
                }
                if !alights.isEmpty {
                    destinationDirections.append(DirectionAccess(routeIndex: routeIndex, direction: direction, boards: boards, alights: alights))
                }
            }
        }

        originDirections.sort { $0.bestDistance < $1.bestDistance }
        destinationDirections.sort { $0.bestDistance < $1.bestDistance }
        originDirections = Array(originDirections.prefix(32))
        destinationDirections = Array(destinationDirections.prefix(32))

        var best: [String: TransitJourney] = [:]

        for first in originDirections {
            for second in destinationDirections where first.routeIndex != second.routeIndex {
                let transferStops = Set(first.direction.stopIndices).intersection(second.direction.stopIndices)
                guard !transferStops.isEmpty else { continue }

                // Pick a handful of cheap transfer points rather than pricing
                // every shared stop; the first leg choice is per stop anyway.
                var candidates: [(stopIndex: Int, cost: CLLocationDistance)] = []
                for stopIndex in transferStops {
                    guard let firstPosition = first.direction.stopIndices.firstIndex(of: stopIndex),
                          let secondPosition = second.direction.stopIndices.firstIndex(of: stopIndex) else { continue }
                    let board = first.boards
                        .filter { $0.position < firstPosition }
                        .min { $0.distance < $1.distance }
                    let alight = second.alights
                        .filter { $0.position > secondPosition }
                        .min { $0.distance < $1.distance }
                    guard let board, let alight else { continue }
                    candidates.append((stopIndex, board.distance + alight.distance))
                }

                for transfer in candidates.sorted(by: { $0.cost < $1.cost }).prefix(3) {
                    guard let firstPosition = first.direction.stopIndices.firstIndex(of: transfer.stopIndex),
                          let secondPosition = second.direction.stopIndices.firstIndex(of: transfer.stopIndex) else { continue }

                    // The closest stop is not necessarily served by the trip
                    // that also reaches the transfer point. Try the nearest few
                    // boarding stops and keep the earliest arrival.
                    var firstPick: (board: AccessBoarding, ride: ScheduledRide)?
                    for board in first.boards
                        .filter({ $0.position < firstPosition })
                        .sorted(by: { $0.distance < $1.distance })
                        .prefix(6) {
                        let walkToBoarding = walkingMinutes(board.distance)
                        guard let ride = store.nextRide(
                            routeIndex: first.routeIndex,
                            direction: first.direction.direction,
                            boardingStopIndex: board.stopIndex,
                            alightingStopIndex: transfer.stopIndex,
                            after: seconds + walkToBoarding * 60,
                            mask: mask,
                            maxWait: maxWaitMinutes * 60
                        ) else { continue }
                        if firstPick.map({ ride.alighting.arrival < $0.ride.alighting.arrival }) ?? true {
                            firstPick = (board, ride)
                        }
                    }
                    guard let firstPick else { continue }

                    var secondPick: (alight: AccessAlighting, ride: ScheduledRide)?
                    for alight in second.alights
                        .filter({ $0.position > secondPosition })
                        .sorted(by: { $0.distance < $1.distance })
                        .prefix(6) {
                        guard let ride = store.nextRide(
                            routeIndex: second.routeIndex,
                            direction: second.direction.direction,
                            boardingStopIndex: transfer.stopIndex,
                            alightingStopIndex: alight.stopIndex,
                            after: firstPick.ride.alighting.arrival + transferBuffer,
                            mask: mask,
                            maxWait: maxWaitMinutes * 60
                        ) else { continue }
                        if secondPick.map({ ride.alighting.arrival < $0.ride.alighting.arrival }) ?? true {
                            secondPick = (alight, ride)
                        }
                    }
                    guard let secondPick else { continue }

                    let board = firstPick.board
                    let firstRide = firstPick.ride
                    let alight = secondPick.alight
                    let secondRide = secondPick.ride
                    let walkToBoarding = walkingMinutes(board.distance)
                    let walkFromAlighting = walkingMinutes(alight.distance)
                    let totalMinutes = max(
                        1,
                        Int((Double(secondRide.alighting.arrival - seconds) / 60).rounded()) + walkFromAlighting
                    )
                    guard totalMinutes <= maxTotalMinutes else { continue }

                    let rideOneMinutes = firstRide.rideMinutes
                    let rideTwoMinutes = secondRide.rideMinutes
                    let departure = TransitClock.date(secondsSinceMidnight: firstRide.boarding.arrival, on: now)
                    let transferArrival = TransitClock.date(secondsSinceMidnight: firstRide.alighting.arrival, on: now)
                    let secondDeparture = TransitClock.date(secondsSinceMidnight: secondRide.boarding.arrival, on: now)
                    let finalArrival = TransitClock.date(secondsSinceMidnight: secondRide.alighting.arrival, on: now)

                    let firstRoute = store.route(at: first.routeIndex)
                    let secondRoute = store.route(at: second.routeIndex)
                    let boardStop = store.stop(at: board.stopIndex)
                    let transferStop = store.stop(at: transfer.stopIndex)
                    let alightStop = store.stop(at: alight.stopIndex)

                    let legs: [TransitJourneyLeg] = [
                        .walk(
                            id: "walk-\(first.routeIndex)-\(first.direction.direction)-to",
                            from: origin,
                            to: boardStop?.coordinate ?? origin,
                            minutes: walkToBoarding,
                            title: "Walk to \(boardStop?.name ?? "the stop")",
                            targetName: boardStop?.name
                        ),
                        .ride(
                            id: "ride-\(first.routeIndex)-\(firstRide.trip.id)",
                            routeIndex: first.routeIndex,
                            direction: first.direction.direction,
                            boardingStopIndex: board.stopIndex,
                            alightingStopIndex: transfer.stopIndex,
                            departure: departure,
                            arrival: transferArrival,
                            minutes: rideOneMinutes,
                            stopCount: max(0, firstRide.alightingPosition - firstRide.boardingPosition),
                            routeShortName: firstRoute?.shortName ?? "?",
                            headsign: first.direction.headsign,
                            mode: firstRoute?.mode ?? .bus,
                            coordinates: store.segmentShape(
                                routeIndex: first.routeIndex,
                                direction: first.direction.direction,
                                fromStopIndex: board.stopIndex,
                                toStopIndex: transfer.stopIndex
                            )
                        ),
                        .walk(
                            id: "walk-transfer-\(transfer.stopIndex)",
                            from: transferStop?.coordinate ?? origin,
                            to: transferStop?.coordinate ?? origin,
                            minutes: max(1, transferBuffer / 60),
                            title: "Transfer at \(transferStop?.name ?? "the stop")",
                            detail: "Wait for \(secondRoute?.shortName ?? "the next line")"
                        ),
                        .ride(
                            id: "ride-\(second.routeIndex)-\(secondRide.trip.id)",
                            routeIndex: second.routeIndex,
                            direction: second.direction.direction,
                            boardingStopIndex: transfer.stopIndex,
                            alightingStopIndex: alight.stopIndex,
                            departure: secondDeparture,
                            arrival: finalArrival,
                            minutes: rideTwoMinutes,
                            stopCount: max(0, secondRide.alightingPosition - secondRide.boardingPosition),
                            routeShortName: secondRoute?.shortName ?? "?",
                            headsign: second.direction.headsign,
                            mode: secondRoute?.mode ?? .bus,
                            coordinates: store.segmentShape(
                                routeIndex: second.routeIndex,
                                direction: second.direction.direction,
                                fromStopIndex: transfer.stopIndex,
                                toStopIndex: alight.stopIndex
                            )
                        ),
                        .walk(
                            id: "walk-\(second.routeIndex)-\(second.direction.direction)-from",
                            from: alightStop?.coordinate ?? destination,
                            to: destination,
                            minutes: walkFromAlighting,
                            title: walkFromAlighting == 0 ? "You have arrived" : "Walk to destination",
                            targetName: destinationName
                        ),
                    ]

                    let waitMinutes = max(
                        0,
                        Int((Double(firstRide.boarding.arrival - seconds) / 60).rounded())
                    ) + max(
                        0,
                        Int((Double(secondRide.boarding.arrival - firstRide.alighting.arrival) / 60).rounded())
                    )

                    let journey = TransitJourney(
                        id: "transfer-\(first.routeIndex)-\(first.direction.direction)-\(second.routeIndex)-\(second.direction.direction)-\(transfer.stopIndex)",
                        legs: legs,
                        departure: now,
                        arrival: now.addingTimeInterval(TimeInterval(totalMinutes * 60)),
                        totalMinutes: totalMinutes,
                        walkMinutes: walkToBoarding + walkFromAlighting,
                        waitMinutes: waitMinutes,
                        transferCount: 1,
                        transfers: [(secondRoute?.shortName ?? "?", transferStop?.name ?? "the stop")]
                    )

                    if let existing = best[journey.id], existing.totalMinutes <= journey.totalMinutes { continue }
                    best[journey.id] = journey
                }
            }
        }

        return Array(best.values)
    }

    // MARK: Ranking

    private static func deduplicated(_ journeys: [TransitJourney]) -> [TransitJourney] {
        var best: [String: TransitJourney] = [:]
        for journey in journeys {
            // Boarding at a different stop, or changing at a different stop on
            // the same pair of lines, is not a different offer. Keep the
            // quickest option for each line sequence and final alighting stop.
            let rides = journey.rideLegs
            let signature = rides.enumerated().map { index, leg -> String in
                let route = "\(leg.routeIndex ?? -1)-\(leg.direction ?? -1)"
                if index == rides.count - 1 {
                    return "\(route)-\(leg.alightingStopIndex ?? -1)"
                }
                return route
            }.joined(separator: "|")
            if let existing = best[signature], existing.totalMinutes <= journey.totalMinutes { continue }
            best[signature] = journey
        }
        return Array(best.values)
    }

    static func rank(
        _ journeys: [TransitJourney],
        store: TransitStore,
        context: JourneyContext,
        decisions: DecisionLog?,
        scorer: PreferenceScorer
    ) -> [TransitJourney] {
        // A Walk-only alternative is not a transit ride and never competes for
        // “Fastest”, “Suggested” or learned scoring. It stays at the end of
        // the list while the transit options keep their normal ranking.
        let walkOnly = journeys.filter(\.isWalkOnly)
        let transit = journeys.filter { !$0.isWalkOnly }
        guard let fastest = transit.min(by: { $0.totalMinutes < $1.totalMinutes }) else {
            return journeys
        }

        let trainingCount = decisions?.trainingDecisions.count ?? 0
        var featuresByID: [String: JourneyFeatures] = [:]
        let scored = transit.map { journey -> TransitJourney in
            let features = JourneyFeatures.make(
                for: journey,
                in: transit,
                context: context,
                store: store,
                decisions: decisions
            )
            featuresByID[journey.id] = features
            return journey.ranking(
                score: scorer.score(features, trainingCount: trainingCount),
                isFastest: false,
                isRecommended: false
            )
        }
        let scores = Dictionary(
            scored.map { ($0.id, $0.score) },
            uniquingKeysWith: { first, _ in first }
        )
        let suggestion = PersonalisationPolicy.suggest(
            scored,
            scores: scores,
            context: context,
            decisions: decisions?.allDecisions ?? [],
            enabled: decisions?.isEnabled ?? false
        )
        let baseline = transit.sorted { lhs, rhs in
            if lhs.totalMinutes != rhs.totalMinutes { return lhs.totalMinutes < rhs.totalMinutes }
            if lhs.transferCount != rhs.transferCount { return lhs.transferCount < rhs.transferCount }
            return lhs.id < rhs.id
        }
        let ordered = suggestion?.ordered ?? baseline
        let personalisationOn = decisions?.isEnabled ?? false
        let suggestedID = personalisationOn ? suggestion?.suggestedID : nil
        let exploring = personalisationOn && (suggestion?.isExploration ?? false)
        let reason: String? = {
            guard let suggestedID,
                  let suggestedJourney = ordered.first(where: { $0.id == suggestedID }),
                  let suggestedFeatures = featuresByID[suggestedID],
                  let fastestFeatures = featuresByID[fastest.id] else { return nil }
            return PersonalisationPolicy.reason(
                suggested: suggestedJourney,
                suggestedFeatures: suggestedFeatures,
                fastest: fastest,
                fastestFeatures: fastestFeatures,
                weights: scorer.learner.explanationWeights
            )
        }()

        // Every offered transit journey is returned: learning and live
        // re-pricing may only choose the first suggestion, never drop or hide
        // an option. Walk-only alternatives follow unchanged.
        let ranked = ordered.map { journey in
            journey.ranking(
                score: journey.score,
                isFastest: journey.id == fastest.id,
                isRecommended: journey.id == suggestedID,
                isExploration: exploring && journey.id == suggestedID,
                personalisationReason: journey.id == suggestedID ? reason : nil
            )
        }
        return ranked + walkOnly
    }

    // MARK: Helpers

    static func walkingMinutes(_ meters: CLLocationDistance) -> Int {
        max(0, Int((meters / walkingMetresPerMinute).rounded()))
    }
}
