import Foundation

/// Limits the map's transit annotations to the rider's picked journey.
///
/// Once a journey is selected, only its own ride lines, stations and vehicles
/// belong on the map; every other line in the city stays hidden. Idle and
/// single-line browsing leave the base station layer untouched.
enum JourneyMapScope {
    /// Rail-like routes (metro, rail, funicular, tram) used by the journey.
    static func railRouteIndices(for journey: TransitJourney, store: TransitStore) -> Set<Int> {
        Set(journey.rideLegs.compactMap { leg in
            guard let routeIndex = leg.routeIndex,
                  let route = store.route(at: routeIndex),
                  StationLayout.isRailLikeMode(route.mode) else {
                return nil
            }
            return routeIndex
        })
    }

    /// True when a vehicle runs on one of the journey's ride legs, in the
    /// leg's direction when the feed specifies one.
    static func includes(_ vehicle: LiveVehicle, in journey: TransitJourney) -> Bool {
        journey.rideLegs.contains { leg in
            guard leg.routeIndex == vehicle.routeIndex else { return false }
            if let direction = leg.direction {
                return vehicle.direction == direction
            }
            return true
        }
    }

    /// Leaves the vehicle list untouched outside a journey; inside a journey
    /// drops every vehicle that is not on one of its picked ride legs.
    static func vehicles(_ vehicles: [LiveVehicle], for journey: TransitJourney?) -> [LiveVehicle] {
        guard let journey else { return vehicles }
        return vehicles.filter { includes($0, in: journey) }
    }
}
