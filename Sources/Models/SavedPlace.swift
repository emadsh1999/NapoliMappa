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

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func matches(stopID otherStopID: String?, coordinate otherCoordinate: CLLocationCoordinate2D) -> Bool {
        if let stopID, let otherStopID, stopID == otherStopID { return true }
        let lhs = CLLocation(latitude: latitude, longitude: longitude)
        let rhs = CLLocation(latitude: otherCoordinate.latitude, longitude: otherCoordinate.longitude)
        return lhs.distance(from: rhs) <= 20
    }
}

/// Widget-side selection. With no last-known location there is no honest
/// "nearest" place, so the caller can show a generic saved place instead.
enum SavedPlaceSelection {
    static func nearest(
        to coordinate: CLLocationCoordinate2D?,
        in places: [SavedPlace]
    ) -> SavedPlace? {
        guard let coordinate else { return nil }
        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return places.min {
            let lhs = CLLocation(latitude: $0.latitude, longitude: $0.longitude)
            let rhs = CLLocation(latitude: $1.latitude, longitude: $1.longitude)
            return origin.distance(from: lhs) < origin.distance(from: rhs)
        }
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
