import ActivityKit
import AppIntents
import Foundation
import UserNotifications

/// Interactive Live Activity button (iOS 17+): ends the followed trip and
/// dismisses the activity without opening the app. The write goes through the
/// App Group one-shot signal so `AppModel` can end the same trip on its next
/// refresh, even if this intent ran in a background app process.
struct EndTripIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End trip"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        TripEndRequest.request()
        for activity in Activity<TripActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map(\.identifier).filter { $0.hasPrefix("howtogo.") }
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
        return .result()
    }
}
