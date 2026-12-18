import SwiftUI

/// Short, plain-language privacy screen linked from Settings.
struct PrivacyView: View {
    var body: some View {
        List {
            Section {
                Text("HowToGo works on this iPhone. There is no account, no ads, no tracking and no third-party analytics.")
            }

            Section("Location") {
                Text("Your location is used on this iPhone to show your dot on the map, find nearby stops and measure walking legs.")
                Text("Background location is on only while a trip is active. It stops when you end the trip.")
            }

            Section("On this iPhone") {
                Text("Saved places stay on this iPhone. They are shared with the HowToGo widget through the app group and sent to your paired Apple Watch over WatchConnectivity. Your last known map position is stored in the app group for the widget.")
                Text("Recent searches stay inside the app, separate from the widget and Watch. They are kept for 3 days and at most 30 entries.")
                Text("Learned route preferences stay on this iPhone and are never uploaded. The decision log keeps shown options, your choice, a rounded origin and destination area (about 150 m) and the time; no names, addresses or exact coordinates. You can switch personalisation off, reset learning or delete the history in Settings.")
            }

            Section("What leaves your iPhone") {
                Text("Live bus data is requested from BusOne for personal use. The app sends GET requests to proxy.busone.app/anm/gtfs-rt/vehicle-positions.json and proxy.busone.app/anm/gtfs-rt/trip-updates.json with the headers Accept, X-BusOne-Use: personal, and X-BusOne-Client and User-Agent identifying HowToGo. No location, destination, stop, account or device ID is sent. The BusOne server can see your IP address and request time.")
                Text("Place search suggestions and walking, car and bike routes use Apple MapKit, which sends your search text, route endpoints and map viewport to Apple. Transit stop search, timetables, saved places, recent searches and route preferences are processed on this iPhone and are not sent to BusOne.")
            }

            Section("Notifications and Live Activities") {
                Text("Reminders are local notifications scheduled on this iPhone; there is no push server. Trip Live Activities receive local updates from the app and widgets read on-device app group data. Neither uploads anything.")
            }

            Section("Your choices") {
                Text("In Settings you can turn route personalisation off, reset learned preferences and delete your route history and recent searches. Deleting saved places is done in Saved Places. You can revoke location or notification permission at any time in iOS Settings.")
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("privacy-screen")
    }
}

#Preview("Privacy") {
    NavigationStack {
        PrivacyView()
    }
}
