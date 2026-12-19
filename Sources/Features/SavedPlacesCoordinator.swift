import Foundation
import CoreLocation

/// Coordinates the saved-place actions that need both the saved-places view
/// model and the map/directions flow: pin drops, saved-place routing, deep
/// links, the watch route fallback and demo seeding. The list itself stays in
/// `SavedPlacesViewModel` / `SavedPlacesController`; this type owns no copy.
@MainActor
final class SavedPlacesCoordinator {
    let viewModel: SavedPlacesViewModel
    var onPlaceSelected: (@MainActor (RoutePlace) -> Void)?
    var onSetDestination: (@MainActor (RoutePlace) -> Void)?
    var onFocusMap: (@MainActor () -> Void)?
    var onOpenSavedPlaces: (@MainActor () -> Void)?
    var onOpenFollowedTrip: (@MainActor () -> Bool)?

    init(viewModel: SavedPlacesViewModel) {
        self.viewModel = viewModel
    }

    /// Drops a pin from a map long-press and asks for an optional name.
    func dropPin(at coordinate: CLLocationCoordinate2D) {
        Task { @MainActor [weak self] in
            let place = await Self.placeForDroppedPin(at: coordinate)
            guard let self else { return }
            self.onPlaceSelected?(place)
            self.viewModel.beginNaming(place)
        }
    }

    private static func placeForDroppedPin(at coordinate: CLLocationCoordinate2D) async -> RoutePlace {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        var name = "Dropped pin"
        var subtitle: String? = String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
        if let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            let street = [placemark.thoroughfare, placemark.subThoroughfare]
                .compactMap { $0 }
                .joined(separator: " ")
            if let candidate = placemark.name?.trimmingCharacters(in: .whitespacesAndNewlines),
               !candidate.isEmpty {
                name = candidate
            } else if !street.isEmpty {
                name = street
            }
            if !street.isEmpty {
                subtitle = street
            }
        }
        return RoutePlace.mapItem(
            name: name,
            subtitle: subtitle,
            coordinate: coordinate,
            nearestStopIndex: nil
        )
    }

    /// Routes to a saved place through the normal destination flow, so saved
    /// stops also use their stable GTFS id after a feed refresh.
    func route(to savedPlace: SavedPlace, store: TransitStore) {
        viewModel.close()
        let place = savedPlace.routePlace(in: store)
        onSetDestination?(place)
        onFocusMap?()
    }

    @discardableResult
    func handleDeepLink(_ url: URL, store: TransitStore) -> Bool {
        if TripActivityLink.isTrip(url) {
            return onOpenFollowedTrip?() ?? false
        }
        guard let id = SavedPlaceLink.savedPlaceID(from: url) else { return false }
        guard let saved = viewModel.places.first(where: { $0.id == id }) else {
            // Keep the link useful after a place was deleted: show the list
            // instead of silently doing nothing.
            onOpenSavedPlaces?()
            return true
        }
        route(to: saved, store: store)
        return true
    }

    /// Resolves a watch route request to the phone's saved record (so a
    /// renamed place keeps its stable GTFS id) or its sent coordinates.
    func watchRoutePlace(for request: WatchRouteRequest) -> SavedPlace {
        viewModel.places.first { $0.id == request.placeID }
            ?? SavedPlace(
                id: request.placeID,
                name: request.name,
                subtitle: request.subtitle,
                latitude: request.latitude,
                longitude: request.longitude
            )
    }

    /// Two stable saved places for the saved-list UI tests and screenshots.
    func seedDemoSavedPlaces(store: TransitStore) {
        let wanted = [("DANTE", "Dante"), ("GARIBALDI", "Garibaldi")]
        for (needle, name) in wanted {
            guard let index = store.stops.firstIndex(where: {
                $0.name.caseInsensitiveCompare(needle) == .orderedSame
            }) else { continue }
            let stop = store.stops[index]
            guard !viewModel.places.contains(where: { $0.stopID == stop.id }) else { continue }
            viewModel.beginNaming(.stop(stop, index: index))
            viewModel.commitPendingName(entered: name)
        }
    }
}
