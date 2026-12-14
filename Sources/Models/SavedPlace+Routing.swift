import Foundation

/// App-only bridge from a persisted saved place to a route destination.
/// Kept out of `SavedPlace.swift` so the widget target can compile the model
/// without the transit store and the rest of the app.
extension SavedPlace {
    init(place: RoutePlace, stopID: String?) {
        self.init(
            name: place.name,
            subtitle: place.subtitle,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            stopID: stopID
        )
    }

    /// Rebuilds a route destination against the current bundle. A stale stop id
    /// falls back to a coordinate search, so a saved place never disappears
    /// when an operator changes its feed.
    func routePlace(in store: TransitStore) -> RoutePlace {
        let stopIndex = stopID.flatMap { id in
            store.stops.firstIndex { $0.id == id }
        }
        return RoutePlace(
            id: "saved-\(id)",
            name: name,
            subtitle: subtitle,
            coordinate: coordinate,
            stopIndex: stopIndex,
            isTransitStop: stopIndex != nil
        )
    }
}
