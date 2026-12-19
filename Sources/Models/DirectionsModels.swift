import Foundation
import CoreLocation
import MapKit

// MARK: - Travel mode (Google-Maps-style tabs)

enum TravelMode: String, CaseIterable, Identifiable {
    case car
    case walking
    case cycling
    case transit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .car: return "Car"
        case .walking: return "Walk"
        case .cycling: return "Bike"
        case .transit: return "Transit"
        }
    }

    var symbol: String {
        switch self {
        case .car: return "car.fill"
        case .walking: return "figure.walk"
        case .cycling: return "bicycle"
        case .transit: return "bus.fill"
        }
    }

    /// MapKit supports car, walking and transit. Cycling is derived from a
    /// walking route at bicycle speed, which is how the app stays offline-safe.
    var mapKitType: MKDirectionsTransportType? {
        switch self {
        case .car: return .automobile
        case .walking: return .walking
        case .cycling: return .walking
        case .transit: return nil
        }
    }
}

// MARK: - Place

/// A destination the user picked from the stop search or from MapKit's local
/// search. `stopIndex` is set when it is a transit stop, which lets the public
/// transport planner skip the "nearest stop" lookup.
struct RoutePlace: Identifiable, Sendable {
    let id: String
    let name: String
    let subtitle: String?
    let coordinate: CLLocationCoordinate2D
    let stopIndex: Int?
    let isTransitStop: Bool

    static func stop(_ stop: Stop, index: Int, subtitle: String? = nil) -> RoutePlace {
        RoutePlace(
            id: "stop-\(stop.id)",
            name: stop.name,
            subtitle: subtitle,
            coordinate: stop.coordinate,
            stopIndex: index,
            isTransitStop: true
        )
    }

    static func mapItem(name: String, subtitle: String?, coordinate: CLLocationCoordinate2D, nearestStopIndex: Int?) -> RoutePlace {
        RoutePlace(
            id: "place-\(name)-\(coordinate.latitude)-\(coordinate.longitude)",
            name: name,
            subtitle: subtitle,
            coordinate: coordinate,
            stopIndex: nearestStopIndex,
            isTransitStop: false
        )
    }
}

// MARK: - MapKit route plan (car / walk / bike)

struct RouteStep: Identifiable, Sendable {
    let id: Int
    let instruction: String
    let distanceMeters: Double
    let symbol: String
}

struct RoutePlan: Identifiable, Sendable {
    let id: String
    let mode: TravelMode
    let distanceMeters: Double
    let durationMinutes: Int
    let coordinates: [CLLocationCoordinate2D]
    let steps: [RouteStep]
    /// True for the cycling estimate, which uses walking geometry at bike speed.
    let isEstimate: Bool

    var distanceText: String {
        distanceMeters < 1000
            ? "\(Int(distanceMeters.rounded())) m"
            : String(format: "%.1f km", distanceMeters / 1000)
    }

    var durationText: String {
        if durationMinutes < 60 { return "\(durationMinutes) min" }
        let hours = durationMinutes / 60
        let minutes = durationMinutes % 60
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
    }
}

// MARK: - Public-transport journey

/// Walking-comfort thresholds shared by the planner, the UI badges and tests.
enum WalkingComfort {
    /// A door-to-door walk longer than this is still offered, but marked
    /// “Long walk” and complemented by a “Walk only” alternative.
    static let longWalkMinutes = 15
}

struct TransitJourneyLeg: Identifiable, Sendable {
    enum Kind: String {
        case walk
        case ride
    }

    let id: String
    let kind: Kind
    let title: String
    let detail: String?
    let minutes: Int
    let coordinates: [CLLocationCoordinate2D]
    /// Measured distance of the resolved walking route (street route or
    /// straight-line fallback), once MapKit has answered.
    let walkDistanceMeters: CLLocationDistance?
    /// True when MapKit failed (after its retry) and the leg is shown as a
    /// straight dotted fallback labelled approximate.
    let isApproximateWalk: Bool
    /// Name of the stop or destination this walk leads to.
    let walkTargetName: String?
    /// Real MapKit street steps. Empty for planner estimates, dashed
    /// fallbacks and transfer waits.
    let walkSteps: [WalkingStep]

    // Ride-only metadata
    let routeIndex: Int?
    let direction: Int?
    let boardingStopIndex: Int?
    let alightingStopIndex: Int?
    let departure: Date?
    let arrival: Date?
    let stopCount: Int
    let mode: TransitMode?
    let routeShortName: String?
    let headsign: String?

    static func walk(
        id: String,
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        minutes: Int,
        title: String,
        detail: String? = nil,
        targetName: String? = nil
    ) -> TransitJourneyLeg {
        TransitJourneyLeg(
            id: id,
            kind: .walk,
            title: title,
            detail: detail,
            minutes: minutes,
            coordinates: [origin, destination],
            walkDistanceMeters: nil,
            isApproximateWalk: false,
            walkTargetName: targetName,
            walkSteps: [],
            routeIndex: nil,
            direction: nil,
            boardingStopIndex: nil,
            alightingStopIndex: nil,
            departure: nil,
            arrival: nil,
            stopCount: 0,
            mode: nil,
            routeShortName: nil,
            headsign: nil
        )
    }

    func shifted(by seconds: TimeInterval) -> TransitJourneyLeg {
        TransitJourneyLeg(
            id: id,
            kind: kind,
            title: title,
            detail: detail,
            minutes: minutes,
            coordinates: coordinates,
            walkDistanceMeters: walkDistanceMeters,
            isApproximateWalk: isApproximateWalk,
            walkTargetName: walkTargetName,
            walkSteps: walkSteps,
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            alightingStopIndex: alightingStopIndex,
            departure: departure?.addingTimeInterval(seconds),
            arrival: arrival?.addingTimeInterval(seconds),
            stopCount: stopCount,
            mode: mode,
            routeShortName: routeShortName,
            headsign: headsign
        )
    }

    /// Replaces a walk leg with the real MapKit geometry and duration.
    func replacingWalk(coordinates: [CLLocationCoordinate2D], minutes: Int) -> TransitJourneyLeg {
        TransitJourneyLeg(
            id: id,
            kind: kind,
            title: title,
            detail: detail,
            minutes: max(1, minutes),
            coordinates: coordinates,
            walkDistanceMeters: nil,
            isApproximateWalk: false,
            walkTargetName: walkTargetName,
            walkSteps: [],
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            alightingStopIndex: alightingStopIndex,
            departure: departure,
            arrival: arrival,
            stopCount: stopCount,
            mode: mode,
            routeShortName: routeShortName,
            headsign: headsign
        )
    }

    /// Replaces a walk leg with the route MapKit resolved — or with the
    /// straight dotted fallback when MapKit failed after its retry. A fallback
    /// keeps zero turn-by-turn steps and is flagged `isApproximateWalk`.
    func replacingWalk(with route: WalkingRoute) -> TransitJourneyLeg {
        TransitJourneyLeg(
            id: id,
            kind: kind,
            title: title,
            detail: detail,
            minutes: max(1, route.minutes),
            coordinates: route.coordinates,
            walkDistanceMeters: route.distanceMeters,
            isApproximateWalk: route.isApproximate,
            walkTargetName: walkTargetName,
            walkSteps: route.steps,
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            alightingStopIndex: alightingStopIndex,
            departure: departure,
            arrival: arrival,
            stopCount: stopCount,
            mode: mode,
            routeShortName: routeShortName,
            headsign: headsign
        )
    }

    static func ride(
        id: String,
        routeIndex: Int,
        direction: Int,
        boardingStopIndex: Int,
        alightingStopIndex: Int,
        departure: Date,
        arrival: Date,
        minutes: Int,
        stopCount: Int,
        routeShortName: String,
        headsign: String,
        mode: TransitMode,
        coordinates: [CLLocationCoordinate2D]
    ) -> TransitJourneyLeg {
        TransitJourneyLeg(
            id: id,
            kind: .ride,
            title: routeShortName,
            detail: headsign,
            minutes: minutes,
            coordinates: coordinates,
            walkDistanceMeters: nil,
            isApproximateWalk: false,
            walkTargetName: nil,
            walkSteps: [],
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            alightingStopIndex: alightingStopIndex,
            departure: departure,
            arrival: arrival,
            stopCount: stopCount,
            mode: mode,
            routeShortName: routeShortName,
            headsign: headsign
        )
    }
}

struct TransitJourney: Identifiable, Sendable {
    let id: String
    let legs: [TransitJourneyLeg]
    let departure: Date
    let arrival: Date
    let totalMinutes: Int
    let walkMinutes: Int
    let waitMinutes: Int
    let transferCount: Int
    let transfers: [(routeShortName: String, stopName: String)]
    private(set) var score: Double = 0
    private(set) var isFastest: Bool = false
    private(set) var isRecommended: Bool = false
    /// True only when the first suggestion is a deliberate exploration of
    /// another mode inside the reasonable set.
    private(set) var isExploration: Bool = false
    /// Short, concrete explanation for the first suggestion.
    private(set) var personalisationReason: String?

    var rideLegs: [TransitJourneyLeg] {
        legs.filter { $0.kind == .ride }
    }

    var primaryRide: TransitJourneyLeg? {
        rideLegs.first
    }

    /// A plain walking option with no transit ride.
    var isWalkOnly: Bool {
        rideLegs.isEmpty
    }

    /// The opening walk to the first boarding stop, in minutes.
    var firstWalkMinutes: Int {
        legs.first(where: { $0.kind == .walk })?.minutes ?? 0
    }

    /// A long opening walk is still offered for a far origin, but flagged so
    /// the rider can see why a “Walk only” alternative sits next to it.
    var isLongWalk: Bool {
        firstWalkMinutes > WalkingComfort.longWalkMinutes
    }

    var totalText: String {
        if totalMinutes < 60 { return "\(totalMinutes) min" }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
    }

    /// Applies MapKit walking routes (street routes and dotted approximate
    /// fallbacks) to the itinerary and rebuilds its totals. Walk legs are
    /// never dropped: a failed MapKit lookup still replaces its two-point
    /// estimate with a labelled approximate route.
    func updatingWalking(using routes: [String: WalkingRoute]) -> TransitJourney {
        var changed = false
        let newLegs = legs.map { leg -> TransitJourneyLeg in
            guard leg.kind == .walk,
                  let route = routes[leg.id],
                  route.isDrawable else { return leg }
            changed = true
            return leg.replacingWalk(with: route)
        }
        guard changed else { return self }

        let newWalkMinutes = newLegs.filter { $0.kind == .walk }.reduce(0) { $0 + $1.minutes }
        let deltaMinutes = newWalkMinutes - walkMinutes
        let newTotal = max(1, totalMinutes + deltaMinutes)
        return TransitJourney(
            id: id,
            legs: newLegs,
            departure: departure,
            arrival: arrival.addingTimeInterval(TimeInterval(deltaMinutes * 60)),
            totalMinutes: newTotal,
            walkMinutes: newWalkMinutes,
            waitMinutes: waitMinutes,
            transferCount: transferCount,
            transfers: transfers,
            score: score,
            isFastest: isFastest,
            isRecommended: isRecommended,
            isExploration: isExploration,
            personalisationReason: personalisationReason
        )
    }

    func ranking(
        score: Double,
        isFastest: Bool,
        isRecommended: Bool,
        isExploration: Bool = false,
        personalisationReason: String? = nil
    ) -> TransitJourney {
        var copy = self
        copy.score = score
        copy.isFastest = isFastest
        copy.isRecommended = isRecommended
        copy.isExploration = isExploration
        copy.personalisationReason = personalisationReason
        return copy
    }

    /// Replaces one ride leg (for example with the next departure after a
    /// missed bus) and moves every later timed leg by the same shift so the
    /// itinerary stays coherent. Totals, arrival and waiting time follow.
    func replacingRide(at index: Int, with leg: TransitJourneyLeg) -> TransitJourney {
        guard legs.indices.contains(index) else { return self }
        let old = legs[index]
        let oldDeparture = old.departure ?? departure
        let newDeparture = leg.departure ?? oldDeparture
        let delta = newDeparture.timeIntervalSince(oldDeparture)
        let deltaMinutes = Int((delta / 60).rounded())
        var newLegs = legs
        newLegs[index] = leg
        if delta != 0 {
            for later in newLegs.indices where later > index {
                newLegs[later] = newLegs[later].shifted(by: delta)
            }
        }
        let newArrival = arrival.addingTimeInterval(delta)
        let newTotal = max(1, Int((newArrival.timeIntervalSince(departure) / 60).rounded()))
        return TransitJourney(
            id: id,
            legs: newLegs,
            departure: departure,
            arrival: newArrival,
            totalMinutes: newTotal,
            walkMinutes: walkMinutes,
            waitMinutes: max(0, waitMinutes + deltaMinutes),
            transferCount: transferCount,
            transfers: transfers,
            score: score,
            isFastest: isFastest,
            isRecommended: isRecommended,
            isExploration: isExploration,
            personalisationReason: personalisationReason
        )
    }

    /// Applies a live delay (or early arrival) to the bus legs. The rider's
    /// departure is unchanged, so extra delay shows up as extra waiting time.
    func shifted(by seconds: TimeInterval) -> TransitJourney {
        let deltaMinutes = Int((seconds / 60).rounded())
        let newTotal = max(1, totalMinutes + deltaMinutes)
        return TransitJourney(
            id: id,
            legs: legs.map { $0.shifted(by: seconds) },
            departure: departure,
            arrival: departure.addingTimeInterval(TimeInterval(newTotal * 60)),
            totalMinutes: newTotal,
            walkMinutes: walkMinutes,
            waitMinutes: max(0, waitMinutes + deltaMinutes),
            transferCount: transferCount,
            transfers: transfers,
            score: score,
            isFastest: isFastest,
            isRecommended: isRecommended,
            isExploration: isExploration,
            personalisationReason: personalisationReason
        )
    }
}

// MARK: - Directions map overlay

enum TransitOverlayRole: Equatable {
    /// The whole line, drawn faintly behind the rider's segment.
    case fullLine
    /// The rider's segment on the current focused leg: opaque with a white casing.
    case userLeg
    /// A ride leg that is part of the journey but not currently focused.
    case otherLeg
}

enum OverlayStyle: Equatable {
    case car
    /// Walking legs always use a dashed walking line. A real street route has
    /// a firmer dash; the straight-line MapKit fallback is a lighter dotted
    /// line and is labelled approximate in the itinerary.
    case walking(approximate: Bool)
    case cycling
    case transit(color: RouteColor, role: TransitOverlayRole)

    /// Dash pattern shared by the MapKit renderer and pure style tests. A
    /// `nil` pattern would draw a solid driving-like line and hide that this
    /// is a walk.
    static func walkingDashPattern(approximate: Bool) -> [NSNumber] {
        approximate ? [1, 8] : [4, 7]
    }
}

struct DirectionsOverlay: Identifiable {
    struct Segment: Identifiable {
        let id: String
        let coordinates: [CLLocationCoordinate2D]
        let style: OverlayStyle
    }

    let id: String
    let segments: [Segment]

    var allCoordinates: [CLLocationCoordinate2D] {
        segments.flatMap(\.coordinates)
    }
}

// MARK: - Live arrival at a journey's boarding stop

struct LiveBusArrival: Identifiable {
    let id: String
    let vehicleID: String
    let vehicleLabel: String?
    let expected: Date
    let minutes: Int
    let routeShortName: String
    let boardingStopName: String
    let isRealtime: Bool
    /// How many stops the bus still has to cover before the boarding stop.
    let stopsAway: Int?
    /// Minutes until the rider should leave, i.e. ETA minus the walk.
    let leaveInMinutes: Int?

    func withLeaveIn(walkMinutes: Int) -> LiveBusArrival {
        LiveBusArrival(
            id: id,
            vehicleID: vehicleID,
            vehicleLabel: vehicleLabel,
            expected: expected,
            minutes: minutes,
            routeShortName: routeShortName,
            boardingStopName: boardingStopName,
            isRealtime: isRealtime,
            stopsAway: stopsAway,
            leaveInMinutes: max(0, minutes - walkMinutes)
        )
    }
}
