import Foundation
import CoreLocation

/// A place the rider chose to keep. Stored in the shared App Group so widgets
/// and the watch can read the same list without their own copy.
struct SavedPlace: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var name: String
    var subtitle: String?
    let latitude: Double
    let longitude: Double
    /// The bundled GTFS stop key, when this place is a stop. The array index is
    /// deliberately not stored: it can move when a refreshed feed adds a stop,
    /// while the GTFS id is stable across bundles.
    let stopID: String?

    init(
        id: String = UUID().uuidString,
        name: String,
        subtitle: String? = nil,
        latitude: Double,
        longitude: Double,
        stopID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
        self.stopID = stopID
    }

    init(place: RoutePlace, stopID: String?) {
        self.init(
            name: place.name,
            subtitle: place.subtitle,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            stopID: stopID
        )
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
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

    func matches(stopID otherStopID: String?, coordinate otherCoordinate: CLLocationCoordinate2D) -> Bool {
        if let stopID, let otherStopID, stopID == otherStopID { return true }
        let lhs = CLLocation(latitude: latitude, longitude: longitude)
        let rhs = CLLocation(latitude: otherCoordinate.latitude, longitude: otherCoordinate.longitude)
        return lhs.distance(from: rhs) <= 20
    }
}

/// Parsing for `howtogo://route?saved=<id>`.
enum SavedPlaceLink {
    static let scheme = "howtogo"

    static func savedPlaceID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let host = url.host?.lowercased()
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard host == "route" || path == "route" else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        return components?.queryItems?
            .first(where: { $0.name.lowercased() == "saved" })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
    }

    static func url(for savedPlaceID: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "route"
        components.queryItems = [URLQueryItem(name: "saved", value: savedPlaceID)]
        return components.url
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
