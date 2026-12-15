import Foundation

/// Shared on-disk locations for app data that widgets and the watch also read.
enum SavedPlaceStorage {
    static let appGroupID = StorageGroup.appGroupID
    static let storageKey = StorageKey.savedPlaces

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static func load(from defaults: UserDefaults? = nil) -> [SavedPlace] {
        let defaults = defaults ?? sharedDefaults
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([SavedPlace].self, from: data) else {
            return []
        }
        return decoded
    }

    static func save(_ places: [SavedPlace], to defaults: UserDefaults? = nil) {
        let defaults = defaults ?? sharedDefaults
        guard let data = try? JSONEncoder().encode(places) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
