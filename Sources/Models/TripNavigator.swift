import Foundation
import CoreLocation

/// A followed vehicle as the navigation state machine sees it. Only the
/// current ride leg's vehicle is passed in; a vehicle from another line can
/// never advance or board this leg.
struct TripVehicleSnapshot: Sendable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let trip: TripSchedule?
    /// GTFS-RT `current_stop_sequence`, 1-based, when published.
    let currentStopSequence: Int?
    let isRealtime: Bool
}

/// The next departure offered when the waited-for vehicle passes without the
/// rider boarding. `nextDeparture` is nil when no later trip runs today.
struct MissedBusOffer: Equatable, Sendable {
    let rideLegID: String
    let routeShortName: String
    let boardingStopName: String
    let missedDeparture: Date
    let nextDeparture: Date?
    let minutesUntilNext: Int?
    let detectedAt: Date
}

/// Transitions worth a gentle haptic or a single short local alert. They are
/// emitted once per actual change, never on every refresh tick.
enum TripNavigationEvent: Equatable, Sendable {
    case reachedStop
    case boarded
    case getOffAtNextStop
    case alighted(rideIndex: Int)
    case missedBus
    case offRoute
    case backOnRoute
    case arrived
}

/// What the compact navigation card shows right now, built by the pure state
/// machine so the UI has no scheduling or GPS logic of its own.
struct TripNavigationInstruction: Equatable, Sendable {
    let primary: String
    let next: String?
    /// Real `MKRoute` turn plus distance to the next turn while walking.
    let turnHint: String?
    let symbol: String
    let phaseTitle: String
    let arrival: Date
    /// 0…1 progress through the whole journey.
    let progress: Double
    let isOffRoute: Bool
}

/// Pure, testable navigation state for a followed journey.
///
/// Unlike a clock-driven progress estimate, every phase change here needs a
/// real signal:
/// - walking → waiting only when GPS reaches the boarding stop;
/// - waiting → on board only when the followed vehicle reaches the stop
///   (or the rider is within it), with a timetable fallback only for legs
///   that have no live vehicle at all;
/// - on board → alighting only when the vehicle reaches the alighting stop or
///   GPS is within 80 m of it, and never before boarding;
/// - walking on a real route more than 60 m off the line is flagged so the
///   app can re-route automatically;
/// - a vehicle that passes the stop while the rider is still waiting creates
///   a missed-bus offer with the next departure;
/// - the final walk ends only at the destination; arrival is terminal.
struct TripNavigator: Equatable, Sendable {
    static let boardingStopRadius: CLLocationDistance = 40
    static let alightingStopRadius: CLLocationDistance = 80
    static let destinationArrivalRadius: CLLocationDistance = 40
    static let offRouteEnterDistance: CLLocationDistance = 60
    static let offRouteExitDistance: CLLocationDistance = 30
    static let vehicleStopTolerance: CLLocationDistance = 60
    static let vehicleRiderTolerance: CLLocationDistance = 60
    static let latchExitRatio: Double = 1.6

    var rideIndex: Int
    var phase: TripProgressPhase
    var nearBoardingStop: Bool
    var nearAlightingStop: Bool
    var rideDelay: TimeInterval
    var readyAt: Date
    /// Walking leg currently being walked, used to detect a replaced route.
    var walkLegID: String?
    /// Distance travelled along the current walking polyline.
    var walkProgressMeters: Double
    var walkDistanceMeters: Double
    var walkStepIndex: Int
    var distanceToNextTurn: Double?
    var distanceFromWalkRoute: Double?
    var isOffRoute: Bool
    var vehicleWasNearBoardingStop: Bool
    var missedBus: MissedBusOffer?
    var stopsRemaining: Int?
    var didAlertNextStop: Bool
    var arrivedAt: Date?

    var hasArrived: Bool { phase == .arrived }

    /// Compatibility snapshot for the Live Activity, watch payload and
    /// per-leg reminder planner, which consume `TripProgress`.
    var progressSnapshot: TripProgress {
        TripProgress(
            rideIndex: rideIndex,
            phase: phase,
            nearBoardingStop: nearBoardingStop,
            nearAlightingStop: nearAlightingStop,
            rideDelay: rideDelay,
            readyAt: readyAt
        )
    }

    // MARK: Entry point

    /// Advances the trip to `now`. Returns nil only for a journey without a
    /// ride leg. Once `.arrived`, the state is terminal.
    static func advance(
        previous: TripNavigator?,
        journey: TransitJourney,
        store: TransitStore,
        now: Date,
        location: CLLocationCoordinate2D?,
        liveETA: [String: LiveBusArrival] = [:],
        vehicle: TripVehicleSnapshot? = nil,
        walkingRoutes: [String: WalkingRoute] = [:],
        destinationName: String = "your destination"
    ) -> TripNavigatorResult? {
        let rides = journey.legs.indices.filter { journey.legs[$0].kind == .ride }
        guard !rides.isEmpty else { return nil }

        var state = previous ?? initialState(journey: journey, rides: rides)
        var events: [TripNavigationEvent] = []

        if state.phase == .arrived {
            let instruction = instruction(
                for: state,
                journey: journey,
                store: store,
                walkingRoutes: walkingRoutes,
                destinationName: destinationName,
                liveETA: liveETA,
                vehicle: vehicle,
                now: now
            )
            return TripNavigatorResult(
                state: state,
                events: [],
                instruction: instruction,
                progressSnapshot: state.progressSnapshot
            )
        }

        state.rideIndex = min(max(state.rideIndex, 0), rides.count - 1)

        // Each loop pass handles one transition. A bounded loop lets a single
        // GPS tick both reach the stop and board a bus that is already there.
        for _ in 0..<8 {
            let before = (state.phase, state.rideIndex)
            step(
                state: &state,
                events: &events,
                journey: journey,
                rides: rides,
                store: store,
                now: now,
                location: location,
                liveETA: liveETA,
                vehicle: vehicle,
                walkingRoutes: walkingRoutes
            )
            if state.phase == .arrived { break }
            if before.0 == state.phase, before.1 == state.rideIndex { break }
        }

        let instruction = instruction(
            for: state,
            journey: journey,
            store: store,
            walkingRoutes: walkingRoutes,
            destinationName: destinationName,
            liveETA: liveETA,
            vehicle: vehicle,
            now: now
        )
        return TripNavigatorResult(
            state: state,
            events: events,
            instruction: instruction,
            progressSnapshot: state.progressSnapshot
        )
    }

    private static func initialState(journey: TransitJourney, rides: [Int]) -> TripNavigator {
        let firstRide = rides[0]
        let walkMinutes = journey.legs[..<firstRide]
            .filter { $0.kind == .walk }
            .reduce(0) { $0 + $1.minutes }
        let firstWalkLegID = journey.legs.indices
            .first { $0 < firstRide && journey.legs[$0].kind == .walk }
            .map { journey.legs[$0].id }
        return TripNavigator(
            rideIndex: 0,
            phase: .walkingToStop,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: journey.departure.addingTimeInterval(TimeInterval(walkMinutes * 60)),
            walkLegID: firstWalkLegID,
            walkProgressMeters: 0,
            walkDistanceMeters: 0,
            walkStepIndex: 0,
            distanceToNextTurn: nil,
            distanceFromWalkRoute: nil,
            isOffRoute: false,
            vehicleWasNearBoardingStop: false,
            missedBus: nil,
            stopsRemaining: nil,
            didAlertNextStop: false,
            arrivedAt: nil
        )
    }

    // MARK: One transition

    private static func step(
        state: inout TripNavigator,
        events: inout [TripNavigationEvent],
        journey: TransitJourney,
        rides: [Int],
        store: TransitStore,
        now: Date,
        location: CLLocationCoordinate2D?,
        liveETA: [String: LiveBusArrival],
        vehicle: TripVehicleSnapshot?,
        walkingRoutes: [String: WalkingRoute]
    ) {
        let rideLegIndex = rides[state.rideIndex]
        let ride = journey.legs[rideLegIndex]
        let scheduledDeparture = ride.departure ?? journey.departure
        let scheduledArrival = ride.arrival ?? journey.arrival

        if let live = liveETA[ride.id] {
            let measured = live.expected.timeIntervalSince(scheduledDeparture)
            state.rideDelay = min(max(measured, -300), 2_700)
        }
        let effectiveDeparture = scheduledDeparture.addingTimeInterval(state.rideDelay)
        let effectiveArrival = scheduledArrival.addingTimeInterval(state.rideDelay)

        let boardingCoordinate = ride.boardingStopIndex.flatMap { store.stopCoordinate(at: $0) }
        let alightingCoordinate = ride.alightingStopIndex.flatMap { store.stopCoordinate(at: $0) }
        let boardingDistance = location.flatMap { coordinate in
            boardingCoordinate.map { Self.distance(coordinate, $0) }
        }
        let alightingDistance = location.flatMap { coordinate in
            alightingCoordinate.map { Self.distance(coordinate, $0) }
        }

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

        switch state.phase {
        case .walkingToStop, .transferWalk, .finalWalk:
            let isFinal = state.phase == .finalWalk
            let walkIndex = walkingLegIndex(
                state: state,
                journey: journey,
                rides: rides,
                final: isFinal
            )
            if let walkIndex {
                let leg = journey.legs[walkIndex]
                state.walkLegID = leg.id
                updateWalkProgress(
                    state: &state,
                    leg: leg,
                    route: walkingRoutes[leg.id],
                    location: location,
                    events: &events
                )
            }

            if isFinal {
                guard let walkIndex,
                      let destination = journey.legs[walkIndex].coordinates.last,
                      let location,
                      Self.distance(location, destination) <= destinationArrivalRadius else {
                    return
                }
                state.phase = .arrived
                state.arrivedAt = now
                state.isOffRoute = false
                state.distanceFromWalkRoute = nil
                events.append(.arrived)
                return
            }

            // Arriving at the stop is GPS-driven, never clock-driven.
            guard state.nearBoardingStop else { return }
            state.phase = .waitingAtStop
            state.vehicleWasNearBoardingStop = false
            events.append(.reachedStop)

        case .waitingAtStop:
            let sequence = vehicle?.currentStopSequence.map { $0 - 1 }
            let boardingPosition = vehicle?.trip.flatMap { trip in
                trip.stops.firstIndex { $0.stopIndex == ride.boardingStopIndex }
            }

            // A vehicle that has already left the boarding stop cannot be
            // boarded. Offer the next departure instead of pretending the
            // rider caught it.
            if let sequence, let boardingPosition, sequence > boardingPosition {
                offerMissedBus(
                    state: &state,
                    ride: ride,
                    rideIndex: state.rideIndex,
                    store: store,
                    now: now,
                    scheduledDeparture: scheduledDeparture,
                    effectiveDeparture: effectiveDeparture,
                    events: &events
                )
                return
            }

            let vehicleAtStop: Bool = {
                guard let vehicle else { return false }
                if let sequence, let boardingPosition, sequence == boardingPosition {
                    return true
                }
                if let boardingCoordinate,
                   Self.distance(vehicle.coordinate, boardingCoordinate) <= vehicleStopTolerance {
                    return true
                }
                return false
            }()
            let vehicleWithinRiderTolerance: Bool = {
                guard let vehicle, let location else { return false }
                return Self.distance(vehicle.coordinate, location) <= vehicleRiderTolerance
            }()
            let vehicleNearStop: Bool = {
                guard let vehicle, let boardingCoordinate else { return false }
                return Self.distance(vehicle.coordinate, boardingCoordinate) <= vehicleStopTolerance
            }()

            if vehicleNearStop {
                state.vehicleWasNearBoardingStop = true
            }

            // A live/timetabled vehicle passes without boarding when it was
            // near the stop and is now pulling away while the rider is still
            // in the waiting phase.
            if vehicle != nil,
               state.vehicleWasNearBoardingStop,
               !vehicleAtStop,
               !vehicleWithinRiderTolerance,
               let vehicle,
               let boardingCoordinate,
               Self.distance(vehicle.coordinate, boardingCoordinate) > vehicleStopTolerance * 1.5 {
                offerMissedBus(
                    state: &state,
                    ride: ride,
                    rideIndex: state.rideIndex,
                    store: store,
                    now: now,
                    scheduledDeparture: scheduledDeparture,
                    effectiveDeparture: effectiveDeparture,
                    events: &events
                )
                return
            }

            // A scheduled metro/train with no vehicle to follow can only be
            // boarded when GPS confirms the rider is at the stop and the
            // timetable departure has arrived.
            let scheduledAtStop = vehicle == nil
                && state.nearBoardingStop
                && now >= effectiveDeparture

            guard state.nearBoardingStop,
                  vehicleAtStop || vehicleWithinRiderTolerance || scheduledAtStop else {
                return
            }

            state.phase = .onBoard
            state.missedBus = nil
            state.vehicleWasNearBoardingStop = false
            state.nearAlightingStop = latch(
                false,
                distance: alightingDistance,
                enter: alightingStopRadius,
                exit: alightingStopRadius * latchExitRatio
            )
            state.didAlertNextStop = false
            state.stopsRemaining = max(0, ride.stopCount)
            events.append(.boarded)

        case .onBoard:
            let sequence = vehicle?.currentStopSequence.map { $0 - 1 }
            let alightingPosition = vehicle?.trip.flatMap { trip in
                trip.stops.firstIndex { $0.stopIndex == ride.alightingStopIndex }
            }
            let boardingPosition = vehicle?.trip.flatMap { trip in
                trip.stops.firstIndex { $0.stopIndex == ride.boardingStopIndex }
            }

            if let sequence,
               let boardingPosition,
               let alightingPosition,
               sequence >= boardingPosition {
                state.stopsRemaining = max(0, alightingPosition - sequence)
            } else if let vehicle, let alightingCoordinate,
                      Self.distance(vehicle.coordinate, alightingCoordinate) <= vehicleStopTolerance {
                state.stopsRemaining = 0
            }

            let vehicleReachedAlighting: Bool = {
                guard let vehicle else { return false }
                if let sequence,
                   let boardingPosition,
                   let alightingPosition,
                   sequence >= boardingPosition,
                   sequence >= alightingPosition {
                    return true
                }
                if let alightingCoordinate,
                   Self.distance(vehicle.coordinate, alightingCoordinate) <= vehicleStopTolerance {
                    return true
                }
                return false
            }()

            // GPS near the alighting stop (80 m latch) also lets the rider
            // alight early, e.g. when the live feed lags inside a tunnel.
            let locationAtAlighting = state.nearAlightingStop && location != nil

            if !state.didAlertNextStop,
               !vehicleReachedAlighting,
               !locationAtAlighting,
               let remaining = state.stopsRemaining,
               remaining <= 1,
               vehicle != nil || location != nil {
                state.didAlertNextStop = true
                events.append(.getOffAtNextStop)
            }

            guard vehicleReachedAlighting || locationAtAlighting else { return }

            let alightedIndex = state.rideIndex
            events.append(.alighted(rideIndex: alightedIndex))
            state.missedBus = nil
            state.vehicleWasNearBoardingStop = false
            state.isOffRoute = false
            state.distanceFromWalkRoute = nil
            state.distanceToNextTurn = nil
            state.walkLegID = nil
            state.walkProgressMeters = 0
            state.walkDistanceMeters = 0
            state.walkStepIndex = 0

            if alightedIndex == rides.count - 1 {
                state.stopsRemaining = 0
                let lastRideLegIndex = rides[alightedIndex]
                let hasEgressWalk = journey.legs.indices.contains { index in
                    index > lastRideLegIndex && journey.legs[index].kind == .walk
                }
                if hasEgressWalk {
                    state.phase = .finalWalk
                } else {
                    state.phase = .arrived
                    state.arrivedAt = now
                    events.append(.arrived)
                }
            } else {
                state.rideIndex = alightedIndex + 1
                state.phase = .transferWalk
                state.nearBoardingStop = false
                state.nearAlightingStop = false
                state.rideDelay = 0
                state.stopsRemaining = nil
                state.didAlertNextStop = false
                state.readyAt = effectiveArrival.addingTimeInterval(
                    TimeInterval(walkMinutes(afterRide: ride, in: journey) * 60)
                )
            }

        case .arrived:
            return
        }

        // Keep the effective-arrival helper referenced for clarity/tests.
        _ = effectiveArrival
    }

    // MARK: Missed bus

    private static func offerMissedBus(
        state: inout TripNavigator,
        ride: TransitJourneyLeg,
        rideIndex: Int,
        store: TransitStore,
        now: Date,
        scheduledDeparture: Date,
        effectiveDeparture: Date,
        events: inout [TripNavigationEvent]
    ) {
        guard state.missedBus == nil else { return }
        let routeName = ride.routeShortName ?? String(localized: "the bus")
        let stopName = ride.boardingStopIndex
            .flatMap { store.stop(at: $0)?.name } ?? String(localized: "the stop")

        var nextDate: Date?
        var minutes: Int?
        if let routeIndex = ride.routeIndex,
           let direction = ride.direction,
           let boardingStopIndex = ride.boardingStopIndex,
           let alightingStopIndex = ride.alightingStopIndex {
            let mask = TransitClock.dayMask(for: now)
            let seconds = TransitClock.secondsSinceMidnight(now)
            // Skip the missed run even when the live vehicle left early, so
            // "Next departure" can never point back at the same trip.
            let scheduledSeconds = TransitClock.secondsSinceMidnight(scheduledDeparture)
            let after = max(seconds, scheduledSeconds + 1)
            if let next = store.nextRide(
                routeIndex: routeIndex,
                direction: direction,
                boardingStopIndex: boardingStopIndex,
                alightingStopIndex: alightingStopIndex,
                after: after,
                mask: mask,
                maxWait: 3 * 60 * 60
            ) {
                let date = TransitClock.date(secondsSinceMidnight: next.boarding.arrival, on: now)
                nextDate = date
                minutes = max(0, Int(ceil(date.timeIntervalSince(now) / 60)))
            }
        }

        let offer = MissedBusOffer(
            rideLegID: ride.id,
            routeShortName: routeName,
            boardingStopName: stopName,
            missedDeparture: effectiveDeparture,
            nextDeparture: nextDate,
            minutesUntilNext: minutes,
            detectedAt: now
        )
        state.missedBus = offer
        events.append(.missedBus)
    }

    // MARK: Walking progress / off-route

    private static func updateWalkProgress(
        state: inout TripNavigator,
        leg: TransitJourneyLeg,
        route: WalkingRoute?,
        location: CLLocationCoordinate2D?,
        events: inout [TripNavigationEvent]
    ) {
        let coordinates = route?.coordinates ?? leg.coordinates
        let totalLength = polylineLength(coordinates)
        state.walkDistanceMeters = totalLength

        // Only a resolved real street route is used for turn-by-turn steps
        // and off-route detection. A straight estimate or dashed fallback
        // never pretends to know the streets.
        let isRealRoute = route.map { !$0.isApproximate && $0.coordinates.count >= 2 } ?? false
        let steps = route?.steps ?? []

        guard let location, coordinates.count >= 2, totalLength >= 20 else {
            state.distanceToNextTurn = nil
            if !isRealRoute { state.distanceFromWalkRoute = nil }
            return
        }

        guard let projection = project(location, onto: coordinates) else { return }
        state.walkProgressMeters = projection.alongMeters
        state.distanceFromWalkRoute = projection.distanceFromRoute

        if isRealRoute {
            let off = state.isOffRoute
                ? projection.distanceFromRoute > offRouteExitDistance
                : projection.distanceFromRoute > offRouteEnterDistance
            if off, !state.isOffRoute {
                state.isOffRoute = true
                events.append(.offRoute)
            } else if !off, state.isOffRoute {
                state.isOffRoute = false
                events.append(.backOnRoute)
            }
        } else {
            state.isOffRoute = false
        }

        if !steps.isEmpty {
            let step = stepProgress(
                steps: steps,
                alongMeters: projection.alongMeters,
                totalLength: totalLength
            )
            state.walkStepIndex = step.index
            state.distanceToNextTurn = step.distanceToNextTurn
        } else {
            state.walkStepIndex = 0
            state.distanceToNextTurn = max(0, totalLength - projection.alongMeters)
        }
    }

    // MARK: Geometry

    struct WalkProjection: Equatable, Sendable {
        let alongMeters: Double
        let distanceFromRoute: Double
        let fraction: Double
        let totalLength: Double
    }

    /// Projects a coordinate onto a polyline using a local equirectangular
    /// approximation. Distances are in metres and accurate enough for walking
    /// steps and a 60 m off-route corridor.
    static func project(
        _ coordinate: CLLocationCoordinate2D,
        onto polyline: [CLLocationCoordinate2D]
    ) -> WalkProjection? {
        guard polyline.count >= 2 else { return nil }
        let latScale = 111_320.0
        let lonScale = 111_320.0 * max(0.1, cos(coordinate.latitude * .pi / 180))

        var cumulative = 0.0
        var bestDistance = Double.infinity
        var bestAlong = 0.0
        var totalLength = 0.0

        for index in 0..<(polyline.count - 1) {
            let a = polyline[index]
            let b = polyline[index + 1]
            let ax = (a.longitude - coordinate.longitude) * lonScale
            let ay = (a.latitude - coordinate.latitude) * latScale
            let bx = (b.longitude - coordinate.longitude) * lonScale
            let by = (b.latitude - coordinate.latitude) * latScale
            let dx = bx - ax
            let dy = by - ay
            let segmentLength = hypot(dx, dy)
            totalLength += segmentLength
            guard segmentLength > 0.01 else { continue }
            let t = min(max(-(ax * dx + ay * dy) / (segmentLength * segmentLength), 0), 1)
            let footX = ax + t * dx
            let footY = ay + t * dy
            let distance = hypot(footX, footY)
            if distance < bestDistance {
                bestDistance = distance
                bestAlong = cumulative + t * segmentLength
            }
            cumulative += segmentLength
        }
        guard totalLength > 0 else { return nil }
        return WalkProjection(
            alongMeters: bestAlong,
            distanceFromRoute: bestDistance,
            fraction: min(max(bestAlong / totalLength, 0), 1),
            totalLength: totalLength
        )
    }

    /// Which MapKit step contains `alongMeters`, and how far remains to its
    /// end (the next turn/destination).
    static func stepProgress(
        steps: [WalkingStep],
        alongMeters: Double,
        totalLength: Double
    ) -> (index: Int, distanceToNextTurn: Double) {
        guard !steps.isEmpty else {
            return (0, max(0, totalLength - alongMeters))
        }
        let stepTotal = steps.reduce(0) { $0 + max(0, $1.distanceMeters) }
        let scale = stepTotal > 0 ? totalLength / stepTotal : 1
        var cumulative = 0.0
        for (index, step) in steps.enumerated() {
            let end = cumulative + max(0, step.distanceMeters) * scale
            if alongMeters <= end || index == steps.count - 1 {
                let remaining = max(0, end - alongMeters)
                return (index, remaining)
            }
            cumulative = end
        }
        return (steps.count - 1, 0)
    }

    static func polylineLength(_ coordinates: [CLLocationCoordinate2D]) -> CLLocationDistance {
        guard coordinates.count >= 2 else { return 0 }
        var total = 0.0
        for index in 0..<(coordinates.count - 1) {
            total += distance(coordinates[index], coordinates[index + 1])
        }
        return total
    }

    static func distance(
        _ a: CLLocationCoordinate2D,
        _ b: CLLocationCoordinate2D
    ) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    static func latch(
        _ current: Bool,
        distance: CLLocationDistance?,
        enter: CLLocationDistance,
        exit: CLLocationDistance
    ) -> Bool {
        guard let distance else { return current }
        if current { return distance <= exit }
        return distance <= enter
    }

    // MARK: Leg helpers

    /// First walk leg of the walking block for the current ride (access or
    /// transfer), or the first walk leg after the final ride when `final`.
    static func walkingLegIndex(
        state: TripNavigator,
        journey: TransitJourney,
        rides: [Int],
        final: Bool
    ) -> Int? {
        if final {
            guard let lastRide = rides.last else { return nil }
            return journey.legs.indices.first { $0 > lastRide && journey.legs[$0].kind == .walk }
        }
        guard rides.indices.contains(state.rideIndex) else { return nil }
        let rideLegIndex = rides[state.rideIndex]
        let previousRide = state.rideIndex > 0 ? rides[state.rideIndex - 1] : -1
        return journey.legs.indices.first { index in
            index > previousRide && index < rideLegIndex && journey.legs[index].kind == .walk
        }
    }

    /// The walking leg currently shown in navigation, if the phase is a
    /// walking phase. Used by the app to re-route the right leg.
    static func currentWalkingLeg(for state: TripNavigator, in journey: TransitJourney) -> TransitJourneyLeg? {
        let rides = journey.legs.indices.filter { journey.legs[$0].kind == .ride }
        guard !rides.isEmpty else { return nil }
        let final = state.phase == .finalWalk
        guard state.phase == .walkingToStop || state.phase == .transferWalk || final else {
            return nil
        }
        guard let index = walkingLegIndex(state: state, journey: journey, rides: rides, final: final) else {
            return nil
        }
        return journey.legs[index]
    }

    static func walkMinutes(afterRide ride: TransitJourneyLeg, in journey: TransitJourney) -> Int {
        guard let index = journey.legs.firstIndex(where: { $0.id == ride.id }) else { return 0 }
        var cursor = index + 1
        var minutes = 0
        while cursor < journey.legs.count, journey.legs[cursor].kind == .walk {
            minutes += journey.legs[cursor].minutes
            cursor += 1
        }
        return minutes
    }

    static func walkMinutes(beforeRideAt rideIndex: Int, in journey: TransitJourney) -> Int {
        let rides = journey.legs.indices.filter { journey.legs[$0].kind == .ride }
        guard rides.indices.contains(rideIndex) else { return 0 }
        let rideLegIndex = rides[rideIndex]
        let previousRide = rideIndex > 0 ? rides[rideIndex - 1] : -1
        return journey.legs.indices
            .filter { $0 > previousRide && $0 < rideLegIndex && journey.legs[$0].kind == .walk }
            .reduce(0) { $0 + journey.legs[$1].minutes }
    }

    // MARK: Instruction builder

    static func instruction(
        for state: TripNavigator,
        journey: TransitJourney,
        store: TransitStore,
        walkingRoutes: [String: WalkingRoute],
        destinationName: String,
        liveETA: [String: LiveBusArrival],
        vehicle: TripVehicleSnapshot?,
        now: Date
    ) -> TripNavigationInstruction {
        let arrivedTitle = String(localized: "You have arrived")
        let arrivedPhase = String(localized: "Arrived")
        let rides = journey.legs.indices.filter { journey.legs[$0].kind == .ride }
        guard rides.indices.contains(state.rideIndex) else {
            return TripNavigationInstruction(
                primary: arrivedTitle,
                next: destinationName,
                turnHint: nil,
                symbol: "checkmark.circle.fill",
                phaseTitle: arrivedPhase,
                arrival: state.arrivedAt ?? journey.arrival,
                progress: 1,
                isOffRoute: false
            )
        }
        let ride = journey.legs[rides[state.rideIndex]]
        let routeName = ride.routeShortName
            ?? ride.routeIndex.flatMap { store.route(at: $0)?.shortName }
            ?? String(localized: "the line")
        let boardingStop = stopName(ride.boardingStopIndex, store: store) ?? String(localized: "the stop")
        let alightingStop = stopName(ride.alightingStopIndex, store: store) ?? String(localized: "your stop")
        let live = liveETA[ride.id]
        let scheduledDeparture = ride.departure ?? journey.departure
        let effectiveDeparture = scheduledDeparture.addingTimeInterval(state.rideDelay)
        let scheduledArrival = ride.arrival ?? journey.arrival

        let progress = progressFraction(state: state, journey: journey, rides: rides)
        let arrival: Date = {
            if state.phase == .arrived { return state.arrivedAt ?? journey.arrival }
            let isLastRide = state.rideIndex == rides.count - 1
            return isLastRide
                ? journey.arrival.addingTimeInterval(state.rideDelay)
                : scheduledArrival.addingTimeInterval(state.rideDelay)
        }()

        let symbol: String
        switch state.phase {
        case .walkingToStop, .transferWalk, .finalWalk:
            symbol = "figure.walk"
        case .waitingAtStop:
            symbol = "clock.fill"
        case .onBoard:
            symbol = rideIcon(for: ride.mode)
        case .arrived:
            symbol = "checkmark.circle.fill"
        }

        func boardingText() -> String {
            let countdown: Int
            if let live, live.isRealtime {
                countdown = max(0, Int(ceil(live.expected.timeIntervalSince(now) / 60)))
            } else {
                countdown = max(0, Int(ceil(effectiveDeparture.timeIntervalSince(now) / 60)))
            }
            return String(
                format: String(localized: "Board line %@ at %@, %@ (%lld min)"),
                routeName,
                boardingStop,
                timeText(effectiveDeparture),
                countdown
            )
        }

        func egressText() -> String? {
            let egress = walkMinutes(afterRide: ride, in: journey)
            let isLastRide = state.rideIndex == rides.count - 1
            guard isLastRide, egress > 0 else { return nil }
            return String(
                format: String(localized: "then walk %lld min to %@"),
                egress,
                destinationName
            )
        }

        func nextRideText() -> String? {
            guard state.rideIndex < rides.count - 1 else { return nil }
            return String(
                format: String(localized: "Then board line %@ at %@"),
                nextRouteName(rideIndex: state.rideIndex + 1, journey: journey, store: store),
                nextBoardingStop(rideIndex: state.rideIndex + 1, journey: journey, store: store)
            )
        }

        switch state.phase {
        case .walkingToStop:
            let minutes = walkMinutes(beforeRideAt: state.rideIndex, in: journey)
            let primary = minutes > 0
                ? String(format: String(localized: "Walk %lld min to %@"), minutes, boardingStop)
                : String(format: String(localized: "Head to %@"), boardingStop)
            let turn = walkingTurnHint(
                state: state,
                journey: journey,
                walkingRoutes: walkingRoutes,
                fallbackMinutes: minutes
            )
            return TripNavigationInstruction(
                primary: primary,
                next: boardingText(),
                turnHint: turn,
                symbol: symbol,
                phaseTitle: String(localized: "Walk"),
                arrival: arrival,
                progress: progress,
                isOffRoute: state.isOffRoute
            )

        case .transferWalk:
            let minutes = walkMinutes(beforeRideAt: state.rideIndex, in: journey)
            let primary = minutes > 0
                ? String(format: String(localized: "Transfer: walk %lld min to %@"), minutes, boardingStop)
                : String(format: String(localized: "Transfer to %@"), boardingStop)
            let turn = walkingTurnHint(
                state: state,
                journey: journey,
                walkingRoutes: walkingRoutes,
                fallbackMinutes: minutes
            )
            return TripNavigationInstruction(
                primary: primary,
                next: boardingText(),
                turnHint: turn,
                symbol: symbol,
                phaseTitle: String(localized: "Transfer"),
                arrival: arrival,
                progress: progress,
                isOffRoute: state.isOffRoute
            )

        case .finalWalk:
            let minutes = walkMinutes(afterRide: ride, in: journey)
            let primary = minutes > 0
                ? String(format: String(localized: "Walk %lld min to %@"), minutes, destinationName)
                : String(format: String(localized: "Walk to %@"), destinationName)
            let turn = walkingTurnHint(
                state: state,
                journey: journey,
                walkingRoutes: walkingRoutes,
                fallbackMinutes: minutes
            )
            return TripNavigationInstruction(
                primary: primary,
                next: arrivedTitle,
                turnHint: turn,
                symbol: symbol,
                phaseTitle: String(localized: "Final walk"),
                arrival: arrival,
                progress: progress,
                isOffRoute: state.isOffRoute
            )

        case .waitingAtStop:
            if let offer = state.missedBus {
                let nextText: String
                if let next = offer.nextDeparture, let minutes = offer.minutesUntilNext {
                    nextText = String(
                        format: String(localized: "Next departure at %@ (%lld min)"),
                        timeText(next),
                        minutes
                    )
                } else {
                    nextText = String(localized: "No more departures today")
                }
                return TripNavigationInstruction(
                    primary: String(
                        format: String(localized: "You missed %@ at %@"),
                        offer.routeShortName,
                        offer.boardingStopName
                    ),
                    next: nextText,
                    turnHint: nil,
                    symbol: "exclamationmark.triangle.fill",
                    phaseTitle: String(localized: "Bus passed"),
                    arrival: arrival,
                    progress: progress,
                    isOffRoute: false
                )
            }
            let next: String
            if state.rideIndex < rides.count - 1 {
                let transferWalk = walkMinutes(afterRide: ride, in: journey)
                let nextStop = nextBoardingStop(rideIndex: state.rideIndex + 1, journey: journey, store: store)
                next = transferWalk > 0
                    ? String(
                        format: String(localized: "Stay on for %lld stops, then walk %lld min to %@"),
                        ride.stopCount,
                        transferWalk,
                        nextStop
                    )
                    : String(
                        format: String(localized: "Stay on for %lld stops, then board at %@"),
                        ride.stopCount,
                        nextStop
                    )
            } else {
                next = String(
                    format: String(localized: "Stay on for %lld stops"),
                    ride.stopCount
                )
            }
            return TripNavigationInstruction(
                primary: boardingText(),
                next: next,
                turnHint: state.vehicleWasNearBoardingStop ? String(localized: "Vehicle is at the stop") : nil,
                symbol: symbol,
                phaseTitle: String(localized: "At stop"),
                arrival: arrival,
                progress: progress,
                isOffRoute: false
            )

        case .onBoard:
            let remaining = state.stopsRemaining ?? ride.stopCount
            let getOff: String = {
                if egressText() != nil {
                    return String(
                        format: String(localized: "Get off at %@, then walk %lld min to %@"),
                        alightingStop,
                        walkMinutes(afterRide: ride, in: journey),
                        destinationName
                    )
                }
                if state.rideIndex < rides.count - 1 {
                    return String(
                        format: String(localized: "Get off at %@, then board line %@ at %@"),
                        alightingStop,
                        nextRouteName(rideIndex: state.rideIndex + 1, journey: journey, store: store),
                        nextBoardingStop(rideIndex: state.rideIndex + 1, journey: journey, store: store)
                    )
                }
                return String(format: String(localized: "Get off at %@"), alightingStop)
            }()
            let getOffShort = String(format: String(localized: "Get off at %@"), alightingStop)
            let primary: String
            let next: String
            if remaining > 1 {
                primary = String(format: String(localized: "Stay on for %lld stops"), remaining)
                next = getOff
            } else if remaining == 1 {
                primary = String(localized: "Get off at the next stop")
                next = getOff
            } else {
                primary = getOffShort
                next = egressText() ?? nextRideText() ?? arrivedTitle
            }
            return TripNavigationInstruction(
                primary: primary,
                next: next,
                turnHint: nil,
                symbol: symbol,
                phaseTitle: String(localized: "On board"),
                arrival: arrival,
                progress: progress,
                isOffRoute: false
            )

        case .arrived:
            return TripNavigationInstruction(
                primary: arrivedTitle,
                next: String(format: String(localized: "at %@"), destinationName),
                turnHint: nil,
                symbol: "checkmark.circle.fill",
                phaseTitle: arrivedPhase,
                arrival: state.arrivedAt ?? journey.arrival,
                progress: 1,
                isOffRoute: false
            )
        }
    }

    private static func walkingTurnHint(
        state: TripNavigator,
        journey: TransitJourney,
        walkingRoutes: [String: WalkingRoute],
        fallbackMinutes: Int
    ) -> String? {
        let rides = journey.legs.indices.filter { journey.legs[$0].kind == .ride }
        let final = state.phase == .finalWalk
        guard let index = walkingLegIndex(state: state, journey: journey, rides: rides, final: final) else {
            return nil
        }
        let leg = journey.legs[index]
        let route = walkingRoutes[leg.id]
        let steps = route?.steps ?? []
        guard !steps.isEmpty else {
            if let remaining = state.distanceToNextTurn, remaining >= 10, !state.isOffRoute {
                return String(format: String(localized: "Continue %@"), distanceText(remaining))
            }
            return nil
        }
        let step = steps[min(max(state.walkStepIndex, 0), steps.count - 1)]
        guard !step.instruction.isEmpty else { return nil }
        if let remaining = state.distanceToNextTurn, remaining >= 5 {
            return String(format: String(localized: "%@ · in %@"), step.instruction, distanceText(remaining))
        }
        return step.instruction
    }

    private static func progressFraction(
        state: TripNavigator,
        journey: TransitJourney,
        rides: [Int]
    ) -> Double {
        if state.phase == .arrived { return 1 }
        let legCount = max(1, journey.legs.count)
        guard rides.indices.contains(state.rideIndex) else { return 0 }
        let rideLegIndex = rides[state.rideIndex]
        let ride = journey.legs[rideLegIndex]
        switch state.phase {
        case .walkingToStop, .transferWalk, .finalWalk:
            let before = max(0, rideLegIndex - 1)
            let legacyFraction = JourneyProgress.fraction(
                state: state,
                ride: ride,
                legIndex: rideLegIndex,
                legCount: legCount,
                final: state.phase == .finalWalk
            )
            return min(max(Double(before) / Double(legCount) + legacyFraction / Double(legCount), 0), 1)
        case .waitingAtStop:
            return min(1, Double(rideLegIndex) / Double(legCount))
        case .onBoard:
            let stops = max(1, ride.stopCount)
            let remaining = min(max(state.stopsRemaining ?? ride.stopCount, 0), stops)
            let done = Double(stops - remaining) / Double(stops)
            return min(1, (Double(rideLegIndex) + 0.2 + 0.6 * done) / Double(legCount))
        case .arrived:
            return 1
        }
    }

    private static func distanceText(_ meters: Double) -> String {
        if meters >= 1_000 {
            return String(format: "%.1f km", meters / 1_000)
        }
        return String(format: String(localized: "%lld m"), Int(meters.rounded()))
    }

    private static func stopName(_ index: Int?, store: TransitStore) -> String? {
        index.flatMap { store.stop(at: $0)?.name }
    }

    private static func nextRouteName(rideIndex: Int, journey: TransitJourney, store: TransitStore) -> String {
        let rides = journey.legs.filter { $0.kind == .ride }
        guard rides.indices.contains(rideIndex) else { return String(localized: "the next line") }
        let leg = rides[rideIndex]
        return leg.routeShortName
            ?? leg.routeIndex.flatMap { store.route(at: $0)?.shortName }
            ?? String(localized: "the next line")
    }

    private static func nextBoardingStop(rideIndex: Int, journey: TransitJourney, store: TransitStore) -> String {
        let rides = journey.legs.filter { $0.kind == .ride }
        guard rides.indices.contains(rideIndex) else { return String(localized: "the next stop") }
        return stopName(rides[rideIndex].boardingStopIndex, store: store) ?? String(localized: "the next stop")
    }

    private static func rideIcon(for mode: TransitMode?) -> String {
        switch mode {
        case .metro: return "tram.fill.tunnel"
        case .rail: return "train.side.front.car"
        case .tram: return "tram.fill"
        case .funicular: return "cablecar.fill"
        case .ferry: return "ferry.fill"
        default: return "bus.fill"
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func timeText(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }
}

/// Small helper kept separate so the progress math reads clearly.
private enum JourneyProgress {
    static func fraction(
        state: TripNavigator,
        ride: TransitJourneyLeg,
        legIndex: Int,
        legCount: Int,
        final: Bool
    ) -> Double {
        if final {
            guard state.walkDistanceMeters > 0 else { return 0.5 }
            return 0.5 * min(max(state.walkProgressMeters / state.walkDistanceMeters, 0), 1)
        }
        guard state.walkDistanceMeters > 0 else { return 0 }
        return min(max(state.walkProgressMeters / state.walkDistanceMeters, 0), 1)
    }
}

/// The pure state machine result: new state, edge events and the exact card
/// instruction computed for this tick.
struct TripNavigatorResult: Equatable, Sendable {
    let state: TripNavigator
    let events: [TripNavigationEvent]
    let instruction: TripNavigationInstruction
    let progressSnapshot: TripProgress
}
