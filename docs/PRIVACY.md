# HowToGo privacy

_Last updated: 20 December 2026_

HowToGo works on your iPhone. There is no account, no advertising, no tracking across apps or websites, and no third-party analytics SDK. This document describes every kind of data the app handles and what, if anything, leaves the device.

## Data processed on this iPhone

### Location

- Location is used on this iPhone to draw your dot on the map, find nearby stops and measure walking legs.
- **Background location is enabled only while a trip is active** (a trip you started and have not ended). In that mode the app uses continuous location updates so it can advance your trip leg, detect an off-route walk and keep trip progress current. Ending the trip immediately stops background updates; the app returns to foreground-only updates while a route card is open, or a single coarse fix when idle.
- Location is never uploaded to BusOne. The app does not send your coordinates in any network request.
- The latest accepted map position is stored on-device in the shared App Group so the Home Screen/Lock Screen widgets can show your position (see below). It is not sent to iCloud or anywhere else.

### Saved places, recent searches and route preferences

| Data | Where it is stored | Retention / control |
|---|---|---|
| Saved places | On this iPhone; shared with the HowToGo widget through App Group `group.com.emad.howtogo` and sent to a paired Apple Watch over WatchConnectivity | Deleted in Saved Places at any time |
| Last known map position | App Group `group.com.emad.howtogo`, for the widget | Overwritten by newer fixes |
| Recent searches | App's private `UserDefaults`, **not** in the App Group, so widgets and the Watch never read them | Kept **3 days (72 hours)** and at most **30 entries**; cleared with Clear recent searches in the search card |
| Route-preference decision log | App's private Application Support (`HowToGo/decisions.json`), rolled to the newest 2,000 decisions | Kept on-device only; never uploaded |
| Learned preference weights | App's private Documents (`PreferenceLearnedWeights.json`) | Kept on-device only; replaced when retrained |

The decision log stores the options that were shown, which option you chose, the time, the modes/lines used, and the origin and destination rounded to a coarse cell of about 150 m. It does **not** store place names, addresses or exact coordinates. The feature vectors used for ranking are derived from those fields and stay in the same file.

Personalisation runs silently on-device and is always on. **HowToGo has no in-app Settings or Privacy screen**, so there is no switch to turn learning off or to reset or delete the decision log. Learning can only move at most one option (the top suggestion) to the top of the list. It never removes, hides or filters options out, and the app still shows every option offered by the timetable plan.

### Notifications, Live Activities and widgets

- Trip reminders are **local notifications** scheduled on the iPhone and are always on for a trip you start or follow. There is no push notification server. iOS asks for notification permission the first time you press **Start trip** or **I'm waiting**; if you decline, reminders are skipped silently and the app does not ask again.
- Lock Screen/Dynamic Island Live Activities are started and updated locally by the app with ActivityKit (`pushType: nil`, local `Activity.update`). There is no push server and no Live Activity push token.
- Home Screen/Lock Screen widgets read saved places and the last known map position from the app's on-device App Group. The saved-places widget uses `MKMapSnapshotter` to render a static map image; this requests map tiles from Apple as a system service, subject to Apple's privacy policy. Widgets do not perform their own network requests and do not read live location.
- Reminders, Live Activities and widgets only contain trip/place information (line, stop names, times, saved place names) and stay on the device.

## What leaves your iPhone

### BusOne live bus feed

The app sends requests to **BusOne Proxy** for live ANM bus positions and trip updates. BusOne is used for **personal, non-commercial use** and asks clients to identify themselves. The exact outgoing requests are:

- `GET https://proxy.busone.app/anm/gtfs-rt/vehicle-positions.json`
- `GET https://proxy.busone.app/anm/gtfs-rt/trip-updates.json`

Headers on both requests:

- `Accept: application/json`
- `X-BusOne-Client: HowToGo/0.2.0 (2; personal iOS app; github.com/emadsh1999/NapoliMappa)`
- `X-BusOne-Use: personal`
- `User-Agent: HowToGo/0.2.0 (2; personal iOS app; github.com/emadsh1999/NapoliMappa)`

The requests have no query parameters and no body. **No location, destination, stop, route query, account identifier, advertising identifier or device identifier is sent.** As with any HTTPS request, BusOne's server can see the IP address and request time, and its own privacy practices apply. The session is ephemeral (no persistent cookies or shared cache).

Destination/stop queries are **not** sent to BusOne: transit-stop matching and timetable planning run on-device against the bundled transit dataset. (If the app later adds a BusOne destination/stop query, this document must be updated before release.)

### Apple MapKit

Place search suggestions (`MKLocalSearchCompleter`), resolving a non-transit place (`MKLocalSearch`), walking/car/bike directions (`MKDirections`) and map tiles/annotations use Apple's MapKit. When those features are used, the typed search text, selected place or route origin/destination coordinates (and map viewport) are sent to Apple to return suggestions, routes and map tiles, subject to Apple's privacy policy. Saved places, recent searches and learned preferences are never attached to those requests by HowToGo.

### Nothing else

Apart from Apple's MapKit services described above (including the widget's `MKMapSnapshotter` map-tile request), there are no other network clients in the app, widget extension or Watch app. There is no analytics, crash-reporting, ads or tracking SDK, no account system and no data broker sharing.

## App Store Connect — App Privacy questionnaire answers

Use these answers in App Store Connect > App Privacy for version 0.2.0 (build 2):

1. **Data Collection:** “No, we do not collect data from this app” → **Data Not Collected**. No data types are selected for collection.
   - Rationale: the developer does not collect or retain data from the app. On-device data stays on the iPhone; the only requests carrying user-entered content go directly to Apple's MapKit as a system service to fulfil the requested search/route, and BusOne requests contain no location, destination, account or device identifier.
2. **Tracking:** **No** (“We do not use data to track users across apps or websites owned by other companies”).
3. **Third-Party Advertising:** **No**.
4. **Developer Advertising or Marketing:** **No**.
5. **Analytics:** **No** (no analytics SDK and no analytics data collected).
6. **Data Linked to the User:** none.
7. **Data Used to Track You:** none.

Review note: if BusOne's own server logs IP addresses and the app is distributed publicly, confirm BusOne's terms/privacy policy and update this section if legal review determines that BusOne acts as more than a real-time service provider. The app itself sends no personal identifiers to BusOne.

## Privacy manifest (`Resources/PrivacyInfo.xcprivacy`)

The app bundle and the widget extension each ship Apple's `PrivacyInfo.xcprivacy`
manifest:

- **Tracking:** `NSPrivacyTracking = false`, no tracking domains. The app does
  not track you across apps or websites.
- **Collected data:** `NSPrivacyCollectedDataTypes` is empty. Nothing is sent
  to the developer or any analytics/ads SDK.
- **Required-reason APIs:** only `NSPrivacyAccessedAPICategoryUserDefaults`
  with reasons `CA92.1` and `1C8F.1` (the app, its widget and the watch payload
  read and write their own preferences, including the shared App Group
  defaults for saved places). No other required-reason API (file timestamps,
  disk space, system boot time, active keyboard) is declared because the code
  does not use them for those purposes.
- The watch app target needs no manifest: it has no App Group, no
  `UserDefaults` required-reason use and no bundled manifest is required for it.

`Tests/PrivacyManifestTests.swift` reads the manifest shipped in the built app
and asserts that tracking/collection stay off and the UserDefaults reasons stay
`CA92.1` and `1C8F.1`. Keep `Resources/PrivacyInfo.xcprivacy`, this document
and the App Store Connect answers in sync if the data flow changes.

## Changes

The Round 10 coordinator split is an on-device refactor only; it does not change any data flow described here. Round 12/13 add the privacy manifest above and make no data-flow change (no new network request, storage location or identifier). Round 14 removes the in-app Settings and Privacy screens; no data flow changes, and the previous stored preference keys are ignored. If a future version changes any data flow (for example adding a server-side search, crash reporting or a BusOne query endpoint), update `docs/PRIVACY.md`, the privacy manifest and the App Store Connect questionnaire in the same release.
