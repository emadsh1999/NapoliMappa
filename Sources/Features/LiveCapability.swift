import Foundation

/// Rules for which modes support live data and Live Activities.
///
/// BusOne remains the only live source for map vehicles and leave-time
/// notifications (`X-BusOne-Client`, `X-BusOne-Use: personal`).
/// `supportsTripActivity` is true for every ride mode that can have a Live
/// Activity — bus, metro, funicular, tram and train — using only scheduled data
/// when no live GTFS-RT feed is available or licensed.
enum LiveCapability {
    static let agency = "ANM"

    /// Trolleybuses are buses with overhead power and appear in the same
    /// surface fleet; trams are rail vehicles and stay schedule-only.
    static func supports(_ route: TransitRoute) -> Bool {
        route.agency == agency && (route.mode == .bus || route.mode == .trolleybus)
    }

    static func supports(routeIndex: Int, store: TransitStore) -> Bool {
        guard let route = store.route(at: routeIndex) else { return false }
        return supports(route)
    }

    static func supports(_ leg: TransitJourneyLeg, store: TransitStore) -> Bool {
        guard let routeIndex = leg.routeIndex else { return false }
        return supports(routeIndex: routeIndex, store: store)
    }

    static func supports(_ journey: TransitJourney, store: TransitStore) -> Bool {
        journey.rideLegs.contains { supports($0, store: store) }
    }

    /// A Live Activity is not a live-data claim. Every ride mode can be
    /// followed; the activity payload separately says whether the current leg
    /// has live data or is running on its scheduled timetable. Only ANM
    /// surface buses can ever set the live flag.
    static func supportsTripActivity(_ leg: TransitJourneyLeg) -> Bool {
        leg.kind == .ride
    }

    static func supportsTripActivity(_ journey: TransitJourney) -> Bool {
        journey.rideLegs.contains { supportsTripActivity($0) }
    }
}
