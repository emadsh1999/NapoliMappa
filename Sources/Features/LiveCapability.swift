import Foundation

/// The single rule for “this line has live ANM data”.
///
/// The BusOne Proxy feed covers ANM surface buses, not metro, rail, funiculars
/// or Trenitalia Line 2. Every feature that could imply live data — map
/// vehicles, countdowns, local notifications and the Live Activity — must use
/// this check instead of testing the mode or the agency ad hoc.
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
}
