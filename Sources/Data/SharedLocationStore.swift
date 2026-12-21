import Foundation
import CoreLocation

/// Plausibility checks shared by the app's location pipeline and the widget
/// extension. They live in this file because both targets compile it, while
/// `LocationProvider.swift` is app-only.
enum LocationValidation {
    /// Anchor used by the bundled Naples network.
    static let serviceAreaCenter = CLLocationCoordinate2D(latitude: 40.8442, longitude: 14.2585)
    /// Generous radius covering the whole bundled network and surrounding
    /// municipalities. A fix farther away is ignored so a bogus cell/Wi-Fi
    /// fix can never drag the map away from Naples (or out onto the ocean).
    static let maxServiceAreaDistance: CLLocationDistance = 80_000
    /// Coordinates within 1 km of Null Island (0°, 0°) are never a real fix.
    static let nullIslandRadius: CLLocationDistance = 1_000

    static func isUsableCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        guard coordinate.latitude.isFinite,
              coordinate.longitude.isFinite,
              CLLocationCoordinate2DIsValid(coordinate) else { return false }
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let nullIsland = CLLocation(latitude: 0, longitude: 0)
        guard location.distance(from: nullIsland) > nullIslandRadius else { return false }
        let naples = CLLocation(
            latitude: serviceAreaCenter.latitude,
            longitude: serviceAreaCenter.longitude
        )
        let distance = location.distance(from: naples)
        return distance.isFinite && distance <= maxServiceAreaDistance
    }
}

/// The last location the app actually knows about. Widgets never ask for
/// location themselves; they only render this value and its timestamp.
struct SharedLocation: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let updatedAt: Date

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var isUsable: Bool {
        LocationValidation.isUsableCoordinate(coordinate)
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
        guard LocationValidation.isUsableCoordinate(location.coordinate) else { return false }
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
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(SharedLocation.self, from: data),
              decoded.isUsable else { return nil }
        return decoded
    }
}
