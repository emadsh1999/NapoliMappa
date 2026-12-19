import Foundation
import CoreLocation

/// The phases of a followed trip. Unlike the old single-ride phase enum this
/// follows the *current ride leg* of a multi-leg itinerary: the rider walks to
/// leg 1's stop, waits, rides, walks to the transfer stop, waits for leg 2,
/// rides, and finally reaches the destination.
enum TripProgressPhase: String, Codable, Hashable, Sendable, CaseIterable {
    case walkingToStop
    case waitingAtStop
    case onBoard
    case transferWalk
    case finalWalk
    case arrived

    var title: String {
        switch self {
        case .walkingToStop: return "Walk to the stop"
        case .waitingAtStop: return "Waiting at the stop"
        case .onBoard: return "On board"
        case .transferWalk: return "Transfer walk"
        case .finalWalk: return "Walk to destination"
        case .arrived: return "Arrived"
        }
    }

    var symbol: String {
        switch self {
        case .walkingToStop: return "figure.walk"
        case .waitingAtStop: return "clock.fill"
        case .onBoard: return "bus.fill"
        case .transferWalk: return "figure.walk.circle"
        case .finalWalk: return "figure.walk"
        case .arrived: return "checkmark.circle.fill"
        }
    }
}

/// Pure, testable progress through a multi-leg journey.
///
/// The model only advances: `rideIndex` and `phase` never move backwards, even
/// if GPS jitters near an earlier stop, the clock is sampled out of order or a
/// late bus update arrives after the scheduled departure. It uses:
/// - the schedule (departure / arrival / walk minutes) as the baseline;
/// - the start time at a boarding stop (within ~40 m, latched with hysteresis);
/// - the alighting stop (within ~80 m, latched with hysteresis) to alight at a
///   transfer before an early/late arrival;
/// - a live bus ETA, which delays both boarding and alighting for that ride, and
///   is carried forward after boarding so a disappearing feed cannot make the
///   rider “arrive” at the old scheduled time.
///
/// The type lives in the model layer and touches no UI, network or ActivityKit,
/// so AppModel, Watch and the Live Activity all share the same current leg.
struct TripProgress: Equatable, Sendable, Codable {
    /// Enter radius for "at the boarding stop".
    static let boardingStopRadius: CLLocationDistance = 40
    /// Enter radius for "at the alighting stop".
    static let alightingStopRadius: CLLocationDistance = 80
    /// Hysteresis: a latched proximity only clears after moving outside
    /// `enterRadius * exitRatio`. This stops a 38 m / 42 m GPS wobble from
    /// flipping the proximity flag every tick.
    static let latchExitRatio: Double = 1.6

    /// Index into `journey.rideLegs` of the ride currently in focus.
    var rideIndex: Int
    var phase: TripProgressPhase
    /// Latched proximity to the current ride's boarding stop.
    var nearBoardingStop: Bool
    /// Latched proximity to the current ride's alighting stop.
    var nearAlightingStop: Bool
    /// Delay learned from the live ETA for the current ride, in seconds. Kept
    /// after boarding so the arrival stays shifted if the feed drops the bus.
    var rideDelay: TimeInterval
    /// Time the access/transfer walk to the current ride's stop is expected to
    /// be complete.
    var readyAt: Date

    // MARK: Entry point

    /// Advances `previous` (or starts a new trip when nil) to `now`.
    /// Returns nil only when the journey has no ride legs.
    static func advance(
        previous: TripProgress?,
        journey: TransitJourney,
        store: TransitStore,
        now: Date,
        location: CLLocationCoordinate2D?,
        liveETA: [String: LiveBusArrival] = [:]
    ) -> TripProgress? {
        let rideLegIndices = journey.legs.indices.filter { journey.legs[$0].kind == .ride }
        guard !rideLegIndices.isEmpty else { return nil }

        if var existing = previous {
            // Terminal and monotonic: once arrived, nothing can undo it.
            if existing.phase == .arrived { return existing }
            existing.rideIndex = min(max(existing.rideIndex, 0), rideLegIndices.count - 1)
            return step(
                from: existing,
                journey: journey,
                rideLegIndices: rideLegIndices,
                store: store,
                now: now,
                location: location,
                liveETA: liveETA
            )
        }

        let firstRideLegIndex = rideLegIndices[0]
        let walkBefore = journey.legs[..<firstRideLegIndex]
            .filter { $0.kind == .walk }
            .reduce(0) { $0 + $1.minutes }
        let initial = TripProgress(
            rideIndex: 0,
            phase: .walkingToStop,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: journey.departure.addingTimeInterval(TimeInterval(walkBefore * 60))
        )
        return step(
            from: initial,
            journey: journey,
            rideLegIndices: rideLegIndices,
            store: store,
            now: now,
            location: location,
            liveETA: liveETA
        )
    }

    // MARK: State machine

    private static func step(
        from start: TripProgress,
        journey: TransitJourney,
        rideLegIndices: [Int],
        store: TransitStore,
        now: Date,
        location: CLLocationCoordinate2D?,
        liveETA: [String: LiveBusArrival]
    ) -> TripProgress {
        var state = start
        let rideCount = rideLegIndices.count

        while state.rideIndex < rideCount {
            let rideLegIndex = rideLegIndices[state.rideIndex]
            let leg = journey.legs[rideLegIndex]
            let isLastRide = state.rideIndex == rideCount - 1

            let scheduledDeparture = leg.departure ?? journey.departure
            let scheduledArrival = leg.arrival ?? journey.arrival

            // A live ETA shifts this ride. Once learned it is carried in
            // `rideDelay`, so a feed gap after boarding cannot reset it.
            if let live = liveETA[leg.id] {
                let measuredDelay = live.expected.timeIntervalSince(scheduledDeparture)
                state.rideDelay = min(max(measuredDelay, -300), 2_700)
            }
            let effectiveDeparture = scheduledDeparture.addingTimeInterval(state.rideDelay)
            let effectiveArrival = scheduledArrival.addingTimeInterval(state.rideDelay)

            let boardingCoordinate = leg.boardingStopIndex.flatMap { store.stop(at: $0)?.coordinate }
            let alightingCoordinate = leg.alightingStopIndex.flatMap { store.stop(at: $0)?.coordinate }
            let boardingDistance = location.flatMap { coordinate in
                boardingCoordinate.map { distance(coordinate, $0) }
            }
            let alightingDistance = location.flatMap { coordinate in
                alightingCoordinate.map { distance(coordinate, $0) }
            }

            // Thresholds with hysteresis, evaluated on every tick.
            state.nearBoardingStop = latch(
                state.nearBoardingStop,
                distance: boardingDistance,
                enter: boardingStopRadius,
                exit: boardingStopRadius * latchExitRatio
            )
            state.nearAlightingStop = latch(
                state.nearAlightingStop,
                distance: alightingDistance,
                enter: alightingStopRadius,
                exit: alightingStopRadius * latchExitRatio
            )

            // 1. Access walk (ride 0) or transfer walk (later rides). Reaching
            //    the boarding stop early, or the schedule's ready time, starts
            //    the wait. Walking never resumes once the wait has begun.
            if state.phase == .walkingToStop || state.phase == .transferWalk {
                if state.nearBoardingStop || now >= state.readyAt || now >= effectiveDeparture {
                    state.phase = .waitingAtStop
                } else {
                    return state
                }
            }

            // 2. Waiting at the stop. A late live bus keeps the rider waiting
            //    past the scheduled departure until the live ETA passes.
            if state.phase == .waitingAtStop {
                if now >= effectiveDeparture {
                    state.phase = .onBoard
                    state.nearAlightingStop = false
                    state.nearAlightingStop = latch(
                        false,
                        distance: alightingDistance,
                        enter: alightingStopRadius,
                        exit: alightingStopRadius * latchExitRatio
                    )
                } else {
                    return state
                }
            }

            // 3. On board. Leave at the scheduled/live-adjusted arrival, or
            //    earlier when GPS shows the alighting stop within 80 m (after
            //    departure). The final ride ends at the destination arrival,
            //    which includes any egress walk.
            if state.phase == .onBoard {
                if isLastRide {
                    let finalArrival = max(
                        effectiveArrival,
                        journey.arrival.addingTimeInterval(state.rideDelay)
                    )
                    if now >= finalArrival {
                        state.phase = .arrived
                        state.readyAt = finalArrival
                    }
                    return state
                }

                let leftBus = now >= effectiveArrival
                    || (state.nearAlightingStop && now >= effectiveDeparture)
                guard leftBus else { return state }

                let nextRideLegIndex = rideLegIndices[state.rideIndex + 1]
                let transferWalkMinutes = journey.legs[(rideLegIndex + 1)..<nextRideLegIndex]
                    .filter { $0.kind == .walk }
                    .reduce(0) { $0 + $1.minutes }

                // Auto-advance to the next ride leg. Everything resets for the
                // new leg except the progress itself, which only moves forward.
                state.rideIndex += 1
                state.phase = .transferWalk
                state.readyAt = effectiveArrival.addingTimeInterval(
                    TimeInterval(transferWalkMinutes * 60)
                )
                state.nearBoardingStop = false
                state.nearAlightingStop = false
                state.rideDelay = 0
                continue
            }

            if state.phase == .arrived { return state }
        }

        return state
    }

    // MARK: Helpers

    /// Latching proximity with hysteresis: enter at `distance <= enter`, stay
    /// latched until `distance > exit`. A missing location keeps the latch.
    static func latch(
        _ current: Bool,
        distance: CLLocationDistance?,
        enter: CLLocationDistance,
        exit: CLLocationDistance
    ) -> Bool {
        guard let distance else { return current }
        if current {
            return distance <= exit
        }
        return distance <= enter
    }

    private static func distance(
        _ a: CLLocationCoordinate2D,
        _ b: CLLocationCoordinate2D
    ) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
