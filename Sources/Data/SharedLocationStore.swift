import Foundation
import CoreLocation

/// The last location the app actually knows about. Widgets never ask for
/// location themselves; they only render this value and its timestamp.
struct SharedLocation: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let updatedAt: Date

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

enum SharedLocationStore {
    static let appGroupID = SavedPlaceStorage.appGroupID
    static let storageKey = StorageKey.lastKnownLocation
    /// A move this large refreshes the widget immediately instead of waiting
    /// for its 20-minute timeline.
    static let significantDistance: CLLocationDistance = 100
    static let widgetKind = "HowToGoWidget"
    static let timelineMinutes = 20

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    @discardableResult
    static func record(_ location: CLLocation, defaults: UserDefaults? = nil) -> Bool {
        let defaults = defaults ?? sharedDefaults
        let previous = lastKnown(from: defaults)
        let current = SharedLocation(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            updatedAt: location.timestamp
        )
        guard let data = try? JSONEncoder().encode(current) else { return false }
        defaults.set(data, forKey: storageKey)

        guard let previous else { return true }
        let from = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
        let moved = from.distance(from: location)
        return moved >= significantDistance
    }

    static func lastKnown(from defaults: UserDefaults? = nil) -> SharedLocation? {
        let defaults = defaults ?? sharedDefaults
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(SharedLocation.self, from: data)
    }
}
