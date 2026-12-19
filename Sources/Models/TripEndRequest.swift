import Foundation

/// Shared one-shot signal from the Live Activity "End trip" interactive
/// intent to `AppModel`. The intent can run in the app process without a
/// scene attached, so instead of touching UI state it writes a timestamp to
/// the App Group defaults; the next refresh ends the matching trip. Both the
/// app and widget extension compile this file.
enum TripEndRequest {
    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: StorageGroup.appGroupID)
    }

    static func request(
        at date: Date = Date(),
        defaults: UserDefaults? = TripEndRequest.sharedDefaults
    ) {
        defaults?.set(date.timeIntervalSinceReferenceDate, forKey: StorageKey.tripEndRequestedAt)
    }

    static func requestedAt(
        defaults: UserDefaults? = TripEndRequest.sharedDefaults
    ) -> Date? {
        guard let defaults,
              let raw = defaults.object(forKey: StorageKey.tripEndRequestedAt) as? Double else {
            return nil
        }
        return Date(timeIntervalSinceReferenceDate: raw)
    }

    /// Returns the request date once and removes it so a single tap ends at
    /// most one trip. Returns nil when no request is pending.
    static func consume(
        defaults: UserDefaults? = TripEndRequest.sharedDefaults
    ) -> Date? {
        guard let requested = requestedAt(defaults: defaults) else { return nil }
        defaults?.removeObject(forKey: StorageKey.tripEndRequestedAt)
        return requested
    }
}
