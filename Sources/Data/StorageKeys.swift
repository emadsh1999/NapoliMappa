import Foundation

/// Typed keys for every value the app stores in `UserDefaults`. Keeping them in
/// one place prevents the same string drifting between the app, widget and
/// watch targets.
enum StorageKey {
    static let travelHistory = "travel_history_v1"
    static let decisionLogMigrated = "decision_log_v1_migrated"
    static let personalisationEnabled = "personalisation_enabled_v1"
    static let personalisationResetAt = "personalisation_reset_at_v1"
    static let savedPlaces = "saved_places_v1"
    static let recentSearches = "recent_searches_v1"
    static let lastKnownLocation = "last_known_location_v1"
    static let mapIs3D = "map_is_3d_v1"
    static let mapStyle = "map_style_v1"
    static let tripRemindersEnabled = "trip_reminders_enabled_v1"
    /// Timestamp (reference date) written by the Live Activity "End trip"
    /// intent and consumed by `AppModel` on its next refresh.
    static let tripEndRequestedAt = "trip_end_requested_at_v1"
    /// Versioned snapshot written by the app for Home Screen and Lock Screen
    /// widgets: saved places, next departures at the favourite stop and the
    /// current trip. Read only by the widget extension.
    static let widgetPayload = "widget_payload_v1"
}

enum StorageGroup {
    static let appGroupID = "group.com.emad.howtogo"
}
