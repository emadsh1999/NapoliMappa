import Foundation
import Observation

/// Owns the on-device list of recent destination searches. This lives in the
/// app's own defaults (not the App Group), keeps at most 30 entries and drops
/// anything older than 72 hours whenever it is loaded, read or foregrounded.
@MainActor
@Observable
final class RecentSearchesStore {
    static let storageKey = StorageKey.recentSearches
    static let maxCount = 30
    static let retentionInterval: TimeInterval = 72 * 60 * 60

    private let defaults: UserDefaults
    private let now: () -> Date
    private(set) var items: [RecentSearch] = []

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        load()
        purgeExpired()
    }

    /// Reads the current list after dropping entries outside the retention
    /// window. `date` is injectable for deterministic tests.
    func recent(at date: Date? = nil) -> [RecentSearch] {
        purgeExpired(at: date)
        return items
    }

    /// Reloads from storage and purges, used when the app returns to foreground.
    func refresh(at date: Date? = nil) {
        load()
        purgeExpired(at: date)
    }

    func record(_ place: RoutePlace, stopID: String?, at date: Date? = nil) {
        let timestamp = date ?? now()
        purgeExpired(at: timestamp)

        let existingID = items.first { item in
            item.matches(stopID: stopID, coordinate: place.coordinate)
        }?.id
        items.removeAll { $0.matches(stopID: stopID, coordinate: place.coordinate) }

        let entry = RecentSearch(
            id: existingID ?? UUID().uuidString,
            name: place.name,
            subtitle: place.subtitle,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            stopID: stopID,
            searchedAt: timestamp
        )
        items.insert(entry, at: 0)
        if items.count > Self.maxCount {
            items.removeLast(items.count - Self.maxCount)
        }
        persist()
    }

    func delete(id: String) {
        let before = items.count
        items.removeAll { $0.id == id }
        if items.count != before {
            persist()
        }
    }

    func clear() {
        guard !items.isEmpty || defaults.object(forKey: Self.storageKey) != nil else { return }
        items = []
        defaults.removeObject(forKey: Self.storageKey)
    }

    /// Removes entries strictly older than 72 hours. An entry exactly 72 hours
    /// old is still within the window; one second later it is gone.
    func purgeExpired(at date: Date? = nil) {
        let reference = date ?? now()
        let before = items.count
        items.removeAll { Self.isExpired($0, at: reference) }
        if items.count != before {
            persist()
        }
    }

    static func isExpired(_ entry: RecentSearch, at date: Date) -> Bool {
        date.timeIntervalSince(entry.searchedAt) > retentionInterval
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([RecentSearch].self, from: data) else {
            items = []
            return
        }
        items = Array(decoded.prefix(Self.maxCount))
    }

    private func persist() {
        guard !items.isEmpty else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: Self.storageKey)
        // Recents must survive an immediate relaunch (including force-quit).
        defaults.synchronize()
    }
}
