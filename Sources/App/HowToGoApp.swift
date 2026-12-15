import SwiftUI
import UserNotifications

@main
struct HowToGoApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            MapScreen()
        }
    }
}
