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

struct RouteStep: Identifiable {
    let id: Int
    let instruction: String
    let distanceMeters: Double
    let symbol: String
}

struct RoutePlan: Identifiable {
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
        detail: String? = nil
    ) -> TransitJourneyLeg {
        TransitJourneyLeg(
            id: id,
            kind: .walk,
            title: title,
            detail: detail,
            minutes: minutes,
            coordinates: [origin, destination],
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

    var rideLegs: [TransitJourneyLeg] {
        legs.filter { $0.kind == .ride }
    }

    var primaryRide: TransitJourneyLeg? {
        rideLegs.first
    }

    /// The first leg that runs on the road network and can therefore carry a
    /// live ANM vehicle. Rail, metro and funicular legs are schedule-only.
    var liveBusRide: TransitJourneyLeg? {
        rideLegs.first { $0.mode?.isRoadTransit == true }
    }

    var totalText: String {
        if totalMinutes < 60 { return "\(totalMinutes) min" }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
    }

    /// Applies real walking durations to the itinerary and rebuilds its totals.
    /// Only legs with a non-approximate route are changed; a dashed fallback
    /// keeps the planner's estimate.
    func updatingWalking(using routes: [String: WalkingRoute]) -> TransitJourney {
        var changed = false
        let newLegs = legs.map { leg -> TransitJourneyLeg in
            guard leg.kind == .walk,
                  let route = routes[leg.id],
                  !route.isApproximate,
                  route.coordinates.count >= 2 else { return leg }
            changed = true
            return leg.replacingWalk(coordinates: route.coordinates, minutes: route.minutes)
        }
        guard changed else { return self }

        let newWalkMinutes = newLegs.filter { $0.kind == .walk }.reduce(0) { $0 + $1.minutes }
        let newTotal = max(1, totalMinutes + newWalkMinutes - walkMinutes)
        return TransitJourney(
            id: id,
            legs: newLegs,
            departure: departure,
            arrival: departure.addingTimeInterval(TimeInterval(newTotal * 60)),
            totalMinutes: newTotal,
            walkMinutes: newWalkMinutes,
            waitMinutes: waitMinutes,
            transferCount: transferCount,
            transfers: transfers,
            score: score,
            isFastest: isFastest,
            isRecommended: isRecommended
        )
    }

    func ranking(score: Double, isFastest: Bool, isRecommended: Bool) -> TransitJourney {
        var copy = self
        copy.score = score
        copy.isFastest = isFastest
        copy.isRecommended = isRecommended
        return copy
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
            isRecommended: isRecommended
        )
    }
}

// MARK: - Directions map overlay

enum TransitOverlayRole {
    /// The whole line, drawn faintly behind the rider's segment.
    case fullLine
    /// The part the rider actually travels, drawn opaque with a white casing.
    case userLeg
}

enum OverlayStyle {
    case car
    /// A walking path. Approximate paths are short dashed connectors where
    /// MapKit had no street route; they are visually distinct from real ones.
    case walking(approximate: Bool)
    case cycling
    case transit(color: RouteColor, role: TransitOverlayRole)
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
