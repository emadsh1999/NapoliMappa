import Foundation
import Observation

/// Pure polling policy for the ANM realtime feed. Keeping it separate makes
/// the battery contract testable: an idle backgrounded app never starts a
/// request, and a scene-active app waits a full interval between attempts.
enum RealtimePollPolicy {
    static func shouldPoll(
        now: Date,
        lastAttempt: Date?,
        isFetching: Bool,
        isSceneActive: Bool,
        isRiding: Bool,
        interval: TimeInterval
    ) -> Bool {
        guard isSceneActive || isRiding else { return false }
        guard !isFetching else { return false }
        guard let lastAttempt else { return true }
        return now.timeIntervalSince(lastAttempt) >= interval
    }
}

enum RealtimePollOutcome {
    case snapshot(ANMRealtimeSnapshot, rerankKeyChanged: Bool)
    case failure
}

/// Owns the 15-second ANM realtime request lifecycle: one in-flight request,
/// no background polling without a followed trip, and a cheap rerank-key check
/// so identical predictions do not rebuild the journey list. The snapshot is
/// deliberately not observed; `AppModel.refresh()` publishes the UI changes.
@MainActor
@Observable
final class RealtimeCoordinator {
    let interval: TimeInterval
    @ObservationIgnored private let fetchSnapshot: @Sendable () async throws -> ANMRealtimeSnapshot
    @ObservationIgnored private(set) var snapshot: ANMRealtimeSnapshot?
    @ObservationIgnored private(set) var lastError = false
    @ObservationIgnored private(set) var isFetching = false
    @ObservationIgnored private(set) var lastAttempt: Date?
    @ObservationIgnored private var rerankKey: Int?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    /// Observable map state derived from the feed. `AppModel` forwards these
    /// properties so views keep observing the same public fields.
    var vehicles: [LiveVehicle] = []
    var feedStatus: FeedStatus = .none
    var nextArrivalDate: Date?

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshCadence: RefreshCadence = .idle

    init(
        interval: TimeInterval = 15,
        fetch: @escaping @Sendable () async throws -> ANMRealtimeSnapshot
    ) {
        self.interval = interval
        self.fetchSnapshot = fetch
    }

    convenience init(
        interval: TimeInterval = 15,
        client: ANMRealtimeClient = ANMRealtimeClient()
    ) {
        self.init(interval: interval, fetch: { try await client.fetch() })
    }

    /// Forces the next poll even when the interval has not elapsed (used when
    /// the rider focuses a different leg or line).
    func resetAttempt() {
        lastAttempt = nil
    }

    /// Drops the cached feed when the rider clears the selected line.
    func reset() {
        pollTask?.cancel()
        pollTask = nil
        snapshot = nil
        lastError = false
        isFetching = false
        lastAttempt = nil
        rerankKey = nil
        vehicles = []
        feedStatus = .none
        nextArrivalDate = nil
    }

    /// Starts a poll when the policy allows it. `onFinish` runs on the main
    /// actor after the request settles; the caller decides whether to rerank
    /// journeys, reschedule reminders or refresh the map.
    @discardableResult
    func pollIfNeeded(
        now: Date,
        isSceneActive: Bool,
        isRiding: Bool,
        rerankKey: @escaping @MainActor (ANMRealtimeSnapshot) -> Int,
        onFinish: @escaping @MainActor (RealtimePollOutcome) -> Void
    ) -> Bool {
        guard RealtimePollPolicy.shouldPoll(
            now: now,
            lastAttempt: lastAttempt,
            isFetching: isFetching,
            isSceneActive: isSceneActive,
            isRiding: isRiding,
            interval: interval
        ) else { return false }

        lastAttempt = now
        isFetching = true
        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.fetchSnapshot()
                guard !Task.isCancelled else { return }
                let newKey = rerankKey(snapshot)
                let changed = newKey != self.rerankKey
                self.snapshot = snapshot
                self.lastError = false
                self.rerankKey = newKey
                self.isFetching = false
                onFinish(.snapshot(snapshot, rerankKeyChanged: changed))
            } catch {
                guard !Task.isCancelled else { return }
                self.lastError = true
                self.isFetching = false
                onFinish(.failure)
            }
        }
        return true
    }

    deinit {
        pollTask?.cancel()
        refreshTask?.cancel()
    }
}

// MARK: - Vehicle matching and map state

extension RealtimeCoordinator {
    /// Rebuilds the focused line's vehicle list from the live feed when a
    /// fresh snapshot exists, otherwise from timetable interpolation.
    func rebuildVehicles(
        store: TransitStore,
        route: TransitRoute,
        routeIndex: Int,
        direction: RouteDirection,
        current: Date
    ) {
        let mask = TransitClock.dayMask(for: current)
        let seconds = TransitClock.secondsSinceMidnight(current)

        var result: [LiveVehicle] = []
        var freshLiveSnapshot: ANMRealtimeSnapshot?

        if LiveCapability.supports(route), let snapshot {
            let externalRouteID = route.id.hasPrefix("ANM:") ? String(route.id.dropFirst(4)) : route.id
            let onRoute = snapshot.vehicles.filter { $0.routeID == externalRouteID }
            for vehicle in onRoute where vehicle.direction == nil || vehicle.direction == direction.direction {
                let trip = matchedLiveTrip(
                    for: vehicle,
                    routeIndex: routeIndex,
                    direction: direction.direction,
                    store: store
                )
                result.append(LiveVehicle(
                    id: "live-\(vehicle.id)",
                    coordinate: vehicle.coordinate,
                    bearing: vehicle.bearing,
                    routeIndex: routeIndex,
                    direction: vehicle.direction ?? direction.direction,
                    trip: trip,
                    label: vehicle.label,
                    isRealtime: true,
                    currentStopSequence: vehicle.currentStopSequence
                ))
            }

            if snapshot.fetchedAt.timeIntervalSinceNow > -120 {
                if !result.isEmpty {
                    vehicles = result
                    feedStatus = .live(snapshot.fetchedAt)
                    return
                }
                // A fresh feed with no bus reporting on this line/direction
                // must not blank the map: fall through to timetable estimates
                // (drawn without the live dot) so the route still shows motion.
                freshLiveSnapshot = snapshot
            }
        }

        // Timetable estimates for lines without a live feed, stale feeds or a
        // direction with no live bus reporting right now.
        let active = store.activeTrips(
            routeIndex: routeIndex,
            direction: direction.direction,
            at: seconds,
            mask: mask
        )

        for trip in active.prefix(12) {
            guard let coordinate = store.position(of: trip, at: seconds) else { continue }
            result.append(LiveVehicle(
                id: "sched-\(trip.id)",
                coordinate: coordinate,
                bearing: nil,
                routeIndex: routeIndex,
                direction: direction.direction,
                trip: trip,
                label: nil,
                isRealtime: false,
                currentStopSequence: nil
            ))
        }

        vehicles = result

        if let freshLiveSnapshot {
            // Keep reporting the feed as live, but the vehicles on the map are
            // timetable estimates until an ANM bus reports on this direction.
            feedStatus = .live(freshLiveSnapshot.fetchedAt)
        } else if !LiveCapability.supports(route) {
            feedStatus = .timetable
        } else if isFetching && snapshot == nil {
            feedStatus = .connecting
        } else if lastError {
            feedStatus = .error
        } else {
            feedStatus = .timetable
        }
    }

    /// Adds live vehicles for every ANM road leg of the selected journey, not
    /// just the line currently highlighted. Each vehicle keeps its own
    /// `routeIndex`, so the map tints it with that leg's colour and label.
    ///
    /// The map is a live view of the picked route: buses in either direction
    /// and buses that already passed the boarding stop still move on the line.
    /// Which bus is actually catchable stays the job of the live-arrival ETA;
    /// hiding passed buses here would make a busy line look empty.
    func appendJourneyVehicles(
        store: TransitStore,
        journey: TransitJourney?,
        isRiding: Bool,
        focusedLeg: TransitJourneyLeg?
    ) {
        guard let journey, let snapshot else { return }

        var seen = Set(vehicles.map(\.id))
        let now = Date()

        // While following a trip, live vehicles follow the focused/current leg;
        // other legs' buses stay off the map until the trip advances.
        let legs: [TransitJourneyLeg]
        if isRiding, let focusedLeg {
            legs = [focusedLeg]
        } else {
            legs = journey.rideLegs
        }

        for leg in legs where LiveCapability.supports(leg, store: store) {
            guard let routeIndex = leg.routeIndex,
                  let direction = leg.direction,
                  let route = store.route(at: routeIndex),
                  LiveCapability.supports(route) else { continue }

            let externalRouteID = route.id.hasPrefix("ANM:")
                ? String(route.id.dropFirst(4))
                : route.id

            for vehicle in snapshot.vehicles where vehicle.routeID == externalRouteID {
                if let timestamp = vehicle.timestamp,
                   now.timeIntervalSince(timestamp) > 120 {
                    continue
                }

                let trip = matchedLiveTrip(
                    for: vehicle,
                    routeIndex: routeIndex,
                    direction: vehicle.direction ?? direction,
                    store: store
                )

                let id = "live-\(vehicle.id)"
                guard !seen.contains(id) else { continue }
                seen.insert(id)
                vehicles.append(LiveVehicle(
                    id: id,
                    coordinate: vehicle.coordinate,
                    bearing: vehicle.bearing,
                    routeIndex: routeIndex,
                    direction: vehicle.direction ?? direction,
                    trip: trip,
                    label: vehicle.label,
                    isRealtime: true,
                    currentStopSequence: vehicle.currentStopSequence
                ))
            }
        }
    }

    func updateNextArrival(
        store: TransitStore,
        selectedStopIndex: Int?,
        routeIndex: Int,
        direction: RouteDirection,
        current: Date
    ) {
        guard let stopIndex = selectedStopIndex else {
            nextArrivalDate = nil
            return
        }

        let mask = TransitClock.dayMask(for: current)
        let seconds = TransitClock.secondsSinceMidnight(current)

        guard let next = store.nextArrival(
            routeIndex: routeIndex,
            direction: direction.direction,
            stopIndex: stopIndex,
            after: seconds,
            mask: mask
        ) else {
            nextArrivalDate = nil
            return
        }

        nextArrivalDate = arrivalDate(
            for: next.trip,
            scheduledSeconds: next.arrival,
            stopIndex: stopIndex,
            current: current,
            store: store
        )
    }

    /// Applies ANM realtime delays when the feed covers this trip and stop.
    private func arrivalDate(
        for trip: TripSchedule,
        scheduledSeconds: Int,
        stopIndex: Int,
        current: Date,
        store: TransitStore
    ) -> Date {
        LiveArrivalCalculator.arrivalDate(
            for: trip,
            scheduledSeconds: scheduledSeconds,
            stopIndex: stopIndex,
            current: current,
            snapshot: snapshot,
            store: store
        )
    }

    /// Attaches a live vehicle to its scheduled trip only when the scheduled
    /// geometry still describes where the vehicle is. A mismatch means the run
    /// was reassigned or diverted; showing its countdown against an unrelated
    /// shape would be worse than showing the vehicle without an ETA.
    private func matchedLiveTrip(
        for vehicle: RealtimeVehicle,
        routeIndex: Int,
        direction: Int,
        store: TransitStore
    ) -> TripSchedule? {
        guard let trip = vehicle.tripID.flatMap({ store.trip(externalID: $0) }) else { return nil }
        guard trip.routeIndex == routeIndex, trip.direction == direction else { return nil }
        guard store.tripShapeMatches(trip, coordinate: vehicle.coordinate) else {
            #if DEBUG
            AppLog.realtime.debug(
                "Shape mismatch: vehicle \(vehicle.id, privacy: .private) is off trip \(trip.externalID, privacy: .private)"
            )
            #endif
            return nil
        }
        return trip
    }

    /// Cheap signature of the live ETAs that actually affect re-ranking
    /// (single-ride bus journeys). Expected times are bucketed to 30 seconds.
    func rerankSignature(
        for snapshot: ANMRealtimeSnapshot?,
        scheduledJourneys: [TransitJourney],
        store: TransitStore,
        now: Date,
        liveArrival: @escaping (TransitJourneyLeg, Date, Int) -> LiveBusArrival?
    ) -> Int {
        RealtimeRerankSignature.make(
            journeys: scheduledJourneys,
            store: store,
            now: now,
            snapshot: snapshot,
            liveArrival: liveArrival
        )
    }

    /// Starts, slows or stops the model clock. There is no timer at all when
    /// the map is idle, which is the primary idle-battery guarantee.
    func updateRefreshLoop(
        cadence: RefreshCadence,
        refresh: @escaping @MainActor () -> Void
    ) {
        guard cadence != refreshCadence || (cadence != .idle && refreshTask == nil) else { return }
        refreshTask?.cancel()
        refreshTask = nil
        refreshCadence = cadence
        guard let interval = cadence.interval else {
            #if DEBUG
            AppLog.refreshSignposter.emitEvent("Refresh loop idle")
            #endif
            return
        }
        #if DEBUG
        AppLog.refreshSignposter.emitEvent("Refresh loop active")
        #endif
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
                guard let self else { return }
                guard self.refreshCadence == cadence else { return }
                let tick = AppLog.refreshSignposter.beginInterval("Refresh tick")
                refresh()
                AppLog.refreshSignposter.endInterval("Refresh tick", tick)
            }
        }
    }
}

// MARK: - Pure live-arrival and rerank calculations

/// Pure realtime-feed calculations shared by the map poller and notifications.
/// Keeping them independent of `AppModel` lets the 15-second polling cadence
/// and re-rank signature be tested without a network or UI.
enum LiveArrivalCalculator {
    static func arrival(
        for leg: TransitJourneyLeg?,
        notBefore: Date?,
        walkMinutesBefore: Int,
        snapshot: ANMRealtimeSnapshot?,
        reference: Date,
        defaultLowerBound: Date,
        store: TransitStore
    ) -> LiveBusArrival? {
        guard let leg, leg.kind == .ride,
              let routeIndex = leg.routeIndex,
              let direction = leg.direction,
              let boardingStopIndex = leg.boardingStopIndex else { return nil }
        let lowerBound = notBefore ?? defaultLowerBound
        // Only claim a live bus the rider could actually board. A feed entry
        // hours after the scheduled departure belongs to a different run.
        let deadline = lowerBound.addingTimeInterval(45 * 60)
        return arrivals(
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            snapshot: snapshot,
            reference: reference,
            store: store
        ).first { arrival in
            arrival.expected >= lowerBound.addingTimeInterval(-30)
                && arrival.expected <= deadline
        }?.withLeaveIn(walkMinutes: walkMinutesBefore)
    }

    static func arrivals(
        routeIndex: Int,
        direction: Int,
        boardingStopIndex: Int,
        snapshot: ANMRealtimeSnapshot?,
        reference: Date,
        store: TransitStore
    ) -> [LiveBusArrival] {
        guard let route = store.route(at: routeIndex),
              LiveCapability.supports(route),
              let snapshot,
              let boardingStop = store.stop(at: boardingStopIndex) else { return [] }

        let externalRouteID = route.id.hasPrefix("ANM:") ? String(route.id.dropFirst(4)) : route.id
        let feedStopID = boardingStop.id.hasPrefix("ANM:") ? String(boardingStop.id.dropFirst(4)) : boardingStop.id

        var result: [LiveBusArrival] = []
        for vehicle in snapshot.vehicles where vehicle.routeID == externalRouteID {
            if let vehicleDirection = vehicle.direction, vehicleDirection != direction { continue }
            guard let tripID = vehicle.tripID,
                  let trip = store.trip(externalID: tripID),
                  let boardingPosition = trip.stops.firstIndex(where: { $0.stopIndex == boardingStopIndex }) else { continue }

            // Drop buses that have already left the boarding stop.
            if let currentStopID = vehicle.currentStopID,
               let currentPosition = trip.stops.firstIndex(where: { stopID(for: $0.stopIndex, store: store) == currentStopID }),
               currentPosition > boardingPosition {
                continue
            }

            let scheduled = TransitClock.date(
                secondsSinceMidnight: trip.stops[boardingPosition].arrival,
                on: reference
            )

            // Trip updates can be minutes behind the vehicle feed, and their
            // absolute times may already be in the past. The measured stop
            // sequence is the freshest delay signal; trip updates are only a
            // fallback.
            let measuredDelay: TimeInterval = {
                if let sequence = vehicle.currentStopSequence,
                   sequence >= 1,
                   sequence <= trip.stops.count {
                    let current = TransitClock.date(
                        secondsSinceMidnight: trip.stops[sequence - 1].arrival,
                        on: reference
                    )
                    return reference.timeIntervalSince(current)
                }
                if let update = snapshot.stopUpdates[tripID]?[feedStopID] {
                    if let time = update.time {
                        return time.timeIntervalSince(scheduled)
                    }
                    if let delay = update.delay {
                        return TimeInterval(delay)
                    }
                }
                return 0
            }()

            // Ignore absurd measurements (wrong service day, parked bus, …).
            let delay = min(max(measuredDelay, -300), 2_700)
            let expected = scheduled.addingTimeInterval(delay)

            guard expected.timeIntervalSince(reference) > -120 else { continue }
            let minutes = max(0, Int((expected.timeIntervalSince(reference) / 60).rounded()))
            // current_stop_sequence is 1-based and identifies the stop the
            // vehicle is working towards. The gap to the boarding stop is how
            // many stops the rider still has to watch the bus pass.
            let stopsAway: Int? = {
                guard let sequence = vehicle.currentStopSequence, sequence >= 1 else { return nil }
                return max(0, boardingPosition - (sequence - 1))
            }()
            result.append(LiveBusArrival(
                id: "live-\(vehicle.id)",
                vehicleID: vehicle.id,
                vehicleLabel: vehicle.label,
                expected: expected,
                minutes: minutes,
                routeShortName: route.shortName,
                boardingStopName: boardingStop.name,
                isRealtime: true,
                stopsAway: stopsAway,
                leaveInMinutes: nil
            ))
        }

        return result.sorted { $0.expected < $1.expected }
    }

    private static func stopID(for stopIndex: Int, store: TransitStore) -> String? {
        guard let stop = store.stop(at: stopIndex) else { return nil }
        return stop.id.hasPrefix("ANM:") ? String(stop.id.dropFirst(4)) : stop.id
    }

    static func arrivalDate(
        for trip: TripSchedule,
        scheduledSeconds: Int,
        stopIndex: Int,
        current: Date,
        snapshot: ANMRealtimeSnapshot?,
        store: TransitStore
    ) -> Date {
        let scheduled = TransitClock.date(secondsSinceMidnight: scheduledSeconds, on: current)
        guard let snapshot,
              !trip.externalID.isEmpty,
              let stop = store.stop(at: stopIndex),
              stop.id.hasPrefix("ANM:"),
              let updates = snapshot.stopUpdates[trip.externalID] else {
            return scheduled
        }

        let feedStopID = String(stop.id.dropFirst(4))
        guard let update = updates[feedStopID] else { return scheduled }
        if let time = update.time {
            return time
        }
        if let delay = update.delay {
            return scheduled.addingTimeInterval(TimeInterval(delay))
        }
        return scheduled
    }
}

/// Cheap signature of the live ETAs that actually affect journey re-ranking
/// (single-ride bus journeys). Expected times are bucketed to 30 seconds so a
/// new poll id with the same prediction is a planner no-op.
enum RealtimeRerankSignature {
    static func make(
        journeys: [TransitJourney],
        store: TransitStore,
        now: Date,
        snapshot: ANMRealtimeSnapshot?,
        liveArrival: (TransitJourneyLeg, Date, Int) -> LiveBusArrival?
    ) -> Int {
        guard snapshot != nil else { return 0 }
        var hasher = Hasher()
        for journey in journeys {
            guard journey.rideLegs.count == 1,
                  let ride = journey.rideLegs.first,
                  let routeIndex = ride.routeIndex,
                  let route = store.route(at: routeIndex),
                  LiveCapability.supports(route),
                  let scheduledDeparture = ride.departure else {
                hasher.combine(journey.id)
                continue
            }
            let walkMinutes = journey.legs.first?.minutes ?? 0
            let walkReady = now.addingTimeInterval(TimeInterval(walkMinutes * 60))
            let earliest = max(walkReady, scheduledDeparture.addingTimeInterval(-600))
            let arrival = liveArrival(ride, earliest, walkMinutes)
            hasher.combine(journey.id)
            if let arrival {
                let bucket = Int((arrival.expected.timeIntervalSince1970 / 30).rounded())
                hasher.combine(bucket)
                hasher.combine(arrival.id)
            } else {
                hasher.combine(0)
            }
        }
        return hasher.finalize()
    }
}
