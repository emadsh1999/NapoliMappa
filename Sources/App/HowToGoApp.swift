import SwiftUI
import UserNotifications

@main
struct HowToGoApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        AppGroupSupport.logContainer(context: "app")
    }

    var body: some Scene {
        WindowGroup {
            MapScreen()
        }
    }
}
