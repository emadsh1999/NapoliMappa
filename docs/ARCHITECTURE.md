# HowToGo architecture

HowToGo is a SwiftUI iPhone app with a watchOS companion, a WidgetKit
extension and an ActivityKit Live Activity. The iPhone app owns the transit
data and the live feed; the other targets render state that the phone sends or
shares through the App Group.

## Targets

| Target | Platform | Responsibility |
| --- | --- | --- |
| `HowToGo` | iOS 17+ | Map UI, transit planning, live feed, personalisation, Live Activity |
| `HowToGoWidgets` | iOS 17+ | Saved-place map widget and the trip Live Activity presentations |
| `HowToGoWatch` | watchOS 10+ | Trip and saved-place screens; no network or transit data |
| `HowToGoTests` | iOS | XCTest and Swift Testing unit tests |
| `HowToGoUITests` | iOS | Launch-level UI tests: single search card, save with Skip, delete confirmation, map/saved-list interactions |

The Xcode project is generated from `project.yml` by XcodeGen. New Swift files
are picked up from the source directories, with a few model/storage files
shared explicitly with the widget and watch targets. The deployment target is
iOS 17; anything newer (Liquid Glass on iOS 26) is `#available`-wrapped with a
tested fallback.

## Dependency direction

```
Views (MapScreen, MapCardView, SavedPlacesView, DirectionsView, …)
        │  @Environment view models + AppModel intents
        ▼
SearchViewModel   SavedPlacesViewModel   MapControlsModel
        │                 │                      │
        │                 ▼                      ▼
        │         SavedPlacesController   UserDefaults (2D/3D, style)
        ▼                 │
RecentSearchesStore       ▼
(app defaults)     SavedPlacesStore ── App Group UserDefaults

AppModel (@MainActor @Observable, orchestrator, 1,757 lines)
        ├── owns the three view models and injects them from MapScreen
        ├── WidgetPublishingCoordinator ── widget payload + WidgetKit reloads
        ├── SavedPlacesCoordinator ─────── pin drop, saved-place routing, deep links
        ├── LocationTrackingCoordinator ── LocationProvider lifecycle + policy
        ├── RealtimeCoordinator ────────── ANM poll, vehicle matching, rerank key
        ├── TripCoordinator ────────────── trip lifecycle, navigation, Live Activity
        ├── DirectionsCoordinator ──────── planning, walking routes, overlay, offers
        ├── PersonalisationService ─────── DecisionLog / PreferenceScorer
        ├── TransitStore ───────────────── bundled GTFS JSON (immutable)
        ├── RoutePlanner / RaptorPlanner / SensibleRoutePolicy (pure)
        ├── WalkingRouter ──────────────── MKDirections
        └── TripLiveActivityController / PhoneWatchSession
```

Lower layers never import SwiftUI or reach back into `AppModel` as a stored
reference. The six coordinators are `@MainActor` and receive explicit inputs
and closures wired once in `AppModel.init`; they hold no strong cycle back to
the model. `AppModel` keeps the public property and method names and forwards
to them, so views, widgets, Watch payloads and tests observe the same API.
The planner types are pure functions over an immutable `TransitStore`, which
is what makes them safe to run concurrently and easy to test with a fixture
timetable.

## App startup and state ownership

`HowToGoApp` creates one `AppModel` for the window. `MapScreen` receives it as
`@State`, creates the `SearchViewModel`, `SavedPlacesViewModel` and
`MapControlsModel` inside the model (or receives injected instances in tests and
previews) and puts all three into the SwiftUI environment. `MapCardView`,
`savedPlaces` views and `MapHeaderControls` read them from the environment
rather than receiving bindings through `AppModel`. `AppModel` keeps references
to the same objects for orchestration: deep links, planner reads of the saved
list, watch/widget sync callbacks and debug launch flags.

`AppModel` is `@MainActor` and uses the Observation framework. Stored
properties that the UI reads are observable. Caches, task handles, timers and
the realtime snapshot are marked `@ObservationIgnored` so a poll does not
invalidate every view. `PersonalisationService` is also `@Observable`; its
`revision` counter is the invalidation signal for the non-observable
`DecisionLog`.

Round 10 split the remaining orchestration into six focused coordinators. The
search, recent-search, saved-place and map-control state had already moved out
in Round 6. `AppModel` is now 1,757 lines and keeps cross-coordinator wiring,
scene/lifecycle forwarding, notifications, watch sync and the public API the
views use.

### Coordinators

| Type | Owns | Notes |
| --- | --- | --- |
| `WidgetPublishingCoordinator` | Shared widget payload build, duplicate suppression and `WidgetCenter` reloads | Injected save/reload closures; no model reference |
| `SavedPlacesCoordinator` | Pin-drop reverse geocoding, saved-place routing, `howtogo://` deep links, watch route fallback, demo seeding | Wraps the existing `SavedPlacesViewModel`/`SavedPlacesController`; owns no saved-place state |
| `LocationTrackingCoordinator` | `LocationProvider` lifecycle, idle/foreground/trip tracking policy, fix timeout, shared-location and widget triggers, observable location state | Depends on the `LocationProviding` protocol so tests can inject a fake |
| `RealtimeCoordinator` | 15-second ANM poll lifecycle, vehicle rebuild, live vehicle append, next-arrival resolution, ANM shape matching, rerank signature, refresh-loop timer | Observable `vehicles`, `feedStatus`, `nextArrivalDate`; snapshot stays unobserved |
| `TripCoordinator` | Trip start/end, waiting, ride tracking, next departure, Live Activity payload/update/end, reminders, focus-vehicle sync, navigation progress, off-route scheduling | Depends on `TripLiveActivitySink` and an optional walking-route closure; explicit model callbacks |
| `DirectionsCoordinator` | Planning requests and request gate, walk/bike/car plans, preview, walking-route resolution/refinement, overlay build, walking reroute, ranked destination offers and trip recording | Observable directions state; explicit model callbacks for selection, realtime reset and search/picker state |

### View models

| Type | Owns | Persistence / side effects |
| --- | --- | --- |
| `SearchViewModel` | Search-card visibility, query, in-flight resolution guard, suggestions via `PlaceSearchModel`, recent-search list operations | Delegates to `RecentSearchesStore`; never navigates |
| `SavedPlacesViewModel` | Saved list, saved-places sheet visibility, pending optional name, pending delete confirmation, rename/move helpers, bookmark decision | Wraps `SavedPlacesController`; `onPlacesChanged` tells `AppModel` to refresh widgets and publish to the watch |
| `MapControlsModel` | `is3D` and `MapLayerOption` style, localised toggle labels | App-container `UserDefaults` keys `StorageKey.mapIs3D` / `StorageKey.mapStyle` |

The view models are `@MainActor @Observable`, contain no `@unchecked Sendable`
types and depend on injected defaults/clock so tests run deterministically.

## Data flow

- **Location**: `CLLocationManager` → `LocationProvider` → `LocationTrackingCoordinator`
  updates observable position/state, records the shared location for widgets and
  calls back into `AppModel` for refresh/reranking and widget publishing. Every fix
  passes through shared plausibility checks (`LocationValidation.isUsableCoordinate`
  / `LocationPolicy.accepts`) that reject NaN/out-of-range coordinates, Null Island
  `(0, 0)`, stale or future timestamps, wide/NaN/negative accuracy and fixes far
  outside the bundled Naples service area, so a bogus cell/Wi-Fi fix can never drag
  the map onto all-blue water or feed MapKit an invalid coordinate. `SharedLocationStore`
  validates before persisting and `displayedCoordinate`/`isSearching` skip unusable
  fixes while retaining the last good position.
- **Realtime buses**: `RealtimeCoordinator` polls BusOne every 15 s while the
  scene is active or a trip is followed, detects a changed rerank key, and
  asks `AppModel` to refresh. Its refresh loop ticks every 1 s while waiting or
  riding (15 s with a route/journey visible, none when idle/backgrounded) so
  progress, follow-camera and Live Activity throttling stay current.
  `AppModel` resolves journeys and pushes the selected vehicles into the map
  and trip coordinator. A fresh feed with no live bus on the focused route or
  direction falls back to schedule-interpolated vehicles (without the live
  dot) rather than blanking the line; a picked journey also appends live buses
  from every picked road leg in either direction.
- **Directions**: a query or destination change calls `DirectionsCoordinator`,
  which gates stale requests, plans transit itineraries and road/walk/bike
  plans, resolves MapKit walking geometry, builds the overlay and records the
  decision context. The coordinator forwards observable state through `AppModel`.
- **Trip**: following a journey asks `TripCoordinator` to start the trip,
  schedule Live Activity/reminders and track progress from location and
  vehicles. Leg changes update focus and may ask `DirectionsCoordinator` for a
  walking reroute; ending the trip stops background tracking and clears the
  Live Activity.
- **Widget/Watch**: `WidgetPublishingCoordinator` builds and saves the shared
  payload only when visible content changes (or on launch/reset/significant
  move); `PhoneWatchSession` publishes saved places and trip snapshots.

## Search card, saved places and recents

`MapScreen` shows one bottom sheet (`MapCardView`) over the map on compact
width and a trailing side panel on iPad/landscape. The sheet uses small/medium/
large detents, `presentationBackgroundInteraction(.enabled(upThrough: .medium))`,
a visible drag indicator, a 24 pt corner radius and
`interactiveDismissDisabled()`. At rest it shows saved-place round chips, an
**Add** chip, the Saved list with **Edit** and the **Recent** section; typing
switches to suggestions/results, and choosing a destination switches the same
sheet to the existing place card and journey UI. VoiceOver order is map first,
then the card; controls keep 44 pt targets, Dynamic Type and Reduce Motion
behaviour.

- **Saved places** — `SavedPlacesController` owns add/rename/move/delete over
  `SavedPlacesStore`. `SavedPlaceName` resolves an optional typed name: trimmed,
  capped at 40 characters, empty/skip falls back to the place name/address/
  "Saved place", and the suggested chips are localised. `SavedPlaceRemoval`
  builds the confirmation title for one place ("Remove X from saved places?")
  or a batch ("Remove N places?"); nothing is deleted until the pending removal
  is confirmed. The App Group JSON format is unchanged, so widgets, the watch
  sync and `howtogo://route?saved=<id>` keep working.
- **Recent searches** — `RecentSearch` + `RecentSearchesStore` live in the
  app's own `UserDefaults` (not the App Group), capped at 30 newest entries.
  Repeated searches of the same stop/coordinate update the date and move the
  entry to the front. Entries strictly older than 72 hours are purged at launch,
  on read and when the scene becomes active; an entry exactly 72 hours old is
  kept. The search card swipes to delete and clears with confirmation. There is
  no in-app Settings or Privacy screen; `deletePersonalisationHistory()` remains
  a maintenance/test entry point that clears the recents as well as the decision
  log and travel history.

## Map controls, stations and Liquid Glass

- **Camera and layers** — `MapControlsModel` persists the 2D/3D toggle and
  layer choice. `MapCameraHelper` is the pure policy: 3D uses elevation
  `.realistic` and a 60° pitch, 2D uses `.flat` and pitch 0, toggling only
  changes pitch while keeping centre, distance and heading, and each
  `MapLayerOption` maps to the matching MapKit configuration. The map keeps
  rotate/tilt gestures enabled, hides the built-in compass in favour of a
  custom `MKCompassButton` that resets north, and preserves recentering,
  `mapFocusToken`, journey fitting and trip-following.
- **Stations and stops** — `StationLayout` groups rail-like stops within 60 m
  into one station (multi-line rings, neutral fallback when colours are
  unusable, key-station mode icons); `StopSelectionPolicy` keeps every rail-
  like stop and only shows bus stops when a bus/trolleybus line is chosen, with
  boarding/alighting largest, in-segment medium and outside stops faded.
  `StopPlanBuilder`/`MapStopPlan` compute the visible-region plan from the
  store and focused journey legs without depending on live timetable shifts, so
  the 15-second vehicle poll does not rebuild the plan. While a journey is
  picked, `StopPlanBuilder` lists only rail stations on that journey's rail
  legs (coloured, labelled and iconised by the picked line) and hides every
  other line's stations; bus stops stay limited to the journey's bus legs.
  `JourneyMapScope` applies the same rule to vehicles, keeping only those on
  the journey's picked route lines in either direction (other lines and
  vehicles stay hidden). The plan is compared
  before touching annotations; `StationBadgeView` draws Apple Maps-style filled
  badges (line colour or neutral blue-grey at interchanges, white glyph,
  28/34/40 pt local/interchange/central min sizes, glyph >= 14 pt, never
  shrinking at any zoom) and `BusStopNumberedView` draws numbered stop badges
  (1..N from `direction.stopIndices`, loop stop shows both numbers as "3 · 17",
  first/last 34 pt, others 28 pt min, boarding/alighting inverted fill colour +
  white digits, outside stops lighter tint same size). `BusStopDeclutter` is a
  pure zoom policy (low = first/last/boarding/alighting/every fifth, medium =
  every second, high = all) using `displayPriority`, never shrinking badges.
  Station/bus name labels are separate collision-managed annotations sitting
  below their badge (`offsetY` clears the 28/34/40 pt circle) so a label can
  never hide its own marker.
- **Stop-timing card** — tapping a numbered bus/trolleybus stop opens
  `StopTimingCardView` inside a `UIHostingController` added to the map with explicit
  Auto Layout constraints (`safeAreaRegions = []`, so the map's ignored safe area does
  not shift it). Tapping a tram station whose lines include at least one tram opens
  the same card, scoped to every tram line calling there, with the rider's tracked
  tram line leading and a compact line chooser when several lines share the station.
  Metro, rail and funicular stations (including rail+tram interchanges) keep the old
  dismiss-only behaviour; interchanges show tram lines only. `syncStopCard(with:)`
  runs from `updateUIView` and again after the visible-region annotation diff,
  because MapKit only reports a usable region after the first SwiftUI update; the
  card shows once the selected marker exists and hides when **Close** or an empty-map
  tap clears the selection, when the stop leaves the active line/journey, or while
  its marker is scrolled out of the viewport (it returns when the marker re-enters).
  Positioning clamps between the window's top safe area + floating header (60 pt) and
  the compact bottom sheet's current detent (`cardBottomInset`), so the card and its
  **Close** button stay tappable above the sheet. The card owns a 15-second
  `TimelineView`; the map's one-second tick never rebuilds it.
  **Board here** and **Set as destination** select the card's route/direction/stop
  through `AppModel.chooseStopFromTimingCard`, which switches the tracked line to a
  different tram line when needed, keeps the station card open, and never clears
  journey state.
- **Motion and accessibility** — Reduce Motion is honoured by the map 2D/3D
  toggle and the Saved-places Edit-mode animation (`withAnimation(nil)`),
  the stop-timing card's VoiceOver label is localised (stop, line, approaching/
  no-service state, clock times and Live/Scheduled tags), and itinerary ride
  leg rows expose the button trait, the "Track this line" hint and a default
  accessibility action matching the tap that focuses the leg.
- **Liquid Glass** — `GlassBackground.swift` is the single entry point for
  custom floating surfaces. It wraps `glassEffect(_:in:)` in
  `#available(iOS 26.0, *)` and falls back to `.ultraThinMaterial` plus outline
  and shadow on iOS 17–25. `GlassGroup` wraps `GlassEffectContainer` and
  `glassSurfaceID` wraps `glassEffectID` for grouped controls and in-place
  morphing (for example the 2D/3D toggle). `.buttonStyle(.glass)` /
  `.glassProminent` are used only on floating custom controls, never on native
  sheets/toolbars and never on a surface that is already glass (the iPad side
  panel disables them). Reduce Transparency switches to an opaque system
  background; Increase Contrast strengthens outlines on every path. SwiftUI
  previews cover light, dark, large Dynamic Type, Reduce Transparency and the
  material fallback; the same two paths can be screenshotted on a simulator
  with `DEMO_REDUCE_TRANSPARENCY=1` and `DEMO_GLASS_FALLBACK=1`.

## Transit planning

1. `TransitStore` loads and indexes the bundled JSON once: stop → trips, route
   directions, shapes, route indices by stop and a coarse spatial grid.
2. `TransitJourneyPlanner` runs a RAPTOR-style round search (up to two
   transfers, walking transfers and access/egress walks), with a direct-line
   fallback from the older planner.
3. `SensibleRoutePolicy` filters and orders the survivors using sensible
   walking/regret limits and transfer penalties.
4. `JourneyFeatures` / `PreferenceScorer` rank the survivors, and
   `PersonalisationPolicy` may reorder only the reasonable set.
5. The UI receives `[TransitJourney]` plus `routePlans` for walk/bike/car.

Planning is CPU-bound and touches no UI state, so `planConcurrently` is a
`@concurrent` entry point. `DirectionsCoordinator` awaits it on a `Task`,
checks `LatestRequestGate`, and discards stale results. A new directions
request cancels the previous task.

## MapKit boundary

The map is a `UIViewRepresentable` around `MKMapView` (`TransitMapView`). It is
kept instead of the SwiftUI `Map` because the app needs custom annotation views,
a route-cased polyline renderer, station clustering, visible-region diffing and
direct camera/pitch control. The coordinator only adds/removes what changed, so
a 15-second vehicle poll does not rebuild the map or the stop plan.

Walking geometry uses `MKDirections` behind `WalkingRouteProvider`. The
straight-line fallback is drawn dashed and checked for water with a best-effort
`CLGeocoder` lookup. `CLGeocoder` and `MKMapItem.placemark` are deprecated in
iOS 26 in favour of `MKReverseGeocodingRequest` / `MKMapItem(location:address:)`;
the replacements are iOS 26-only, so the app keeps the iOS 17-compatible calls
and records the upgrade in the report.

## Persistence

| Data | Location | Format |
| --- | --- | --- |
| Bundled timetable | `Resources/napoli_transit.json` | Immutable JSON |
| Curated data fixes | `Resources/route_overrides.json` | Immutable JSON override |
| Saved places | App Group `UserDefaults` | Codable JSON |
| Last-known location | App Group `UserDefaults` | Codable JSON |
| Recent searches | App-container `UserDefaults` (not App Group) | Codable JSON, max 30, 72 h |
| Map 2D/3D and layer | App-container `UserDefaults` | Bool / raw string |
| Decision log | Application Support | JSON file (newest 2000) |
| Learned weights | Documents | JSON file |
| Personalisation reset marker | `UserDefaults` | Date |

The App Group is used only for data the widget or watch must read. Recent
searches, the decision log and the learned model stay in the app container
because no other target needs them. `StorageKey` and `StorageGroup` centralise
the strings.

`Resources/PrivacyInfo.xcprivacy` ships in the app bundle and in the widget
extension (the watch target needs none). It declares no tracking and no
collected data, and lists only the `UserDefaults` required-reason API with
`CA92.1` and `1C8F.1`. `PrivacyManifestTests` checks the bundled plist against these
invariants; `docs/PRIVACY.md` records the same statement for App Store Connect.

## Live Activity, widgets and watch

`TripActivityBuilder` turns the current `TripProgress` into a
`TripActivityAttributes.ContentState`. `TripLiveActivityController` wraps
ActivityKit and uses `ActivityContent`, `staleDate` and the modern
`ActivityConfiguration` lock-screen + Dynamic Island presentations.

The widget `TimelineProvider` reads the shared location and saved places,
renders a MapKit snapshot and asks WidgetKit to refresh every 20 minutes. It
does not call the live bus feed. The widget opts out of iOS 17's default content
margins so the snapshot fills the family, and uses
`containerBackground(for: .widget)`. Both watch screens use
`containerBackground(for: .navigation)` (watchOS 10).

`PhoneWatchSession` and `WatchSessionModel` exchange Codable payloads through
`WCSession`. The watch never loads GTFS or the realtime feed; it sends a route
request and renders the trip snapshot the phone publishes.

## Localisation

`Resources/Localizable.xcstrings` holds the English source strings and Italian
translations. `SWIFT_EMIT_LOC_STRINGS` extracts SwiftUI literals and
`String(localized:)` keys; formatted strings use positional arguments in
Italian. Round 6 added translations for the search card, naming/deletion,
recents, map controls, station labels and glass accessibility labels, and
`LocalizationTests` checks the compiled Italian `.lproj` bundle in
the test host.

## Source layout

```
Sources/
  App/        App entry, MapScreen, MapCardView (single search/directions
              sheet), SearchViewModel, SavedPlacesViewModel, MapControlsModel,
              GlassBackground, route colours, notification delegate
  Map/        MKMapView wrapper, annotations, station layout/stop plan,
              MapCameraHelper, route overlays and cased polyline renderer
  Models/     Transit models, directions models, saved places/recent searches,
              TripProgress/TripNavigator, Live Activity attributes, widget and
              watch payloads
  Data/       TransitStore, GTFS freshness, realtime client, saved-places and
              recent-search stores, location provider, shared App Group storage
  Features/   AppModel and the six coordinators, personalisation, planners and
              policies, walking router, journey overlay builder, SwiftUI
              directions/offers/saved views, Live Activity, notifications and
              widget publishing helpers
  Watch/      Shared watch payloads + PhoneWatchSession bridge
WatchApp/     watchOS companion app
WidgetExtension/  Saved-place widget + trip Live Activity presentations
Tests/        XCTest + Swift Testing suites, including characterizations and
              the Round 8 transit data-quality regressions
UITests/      Launch-level UI tests
```

## Concurrency rules

- The project builds with Swift 6 language mode and strict concurrency.
- UI models and coordinators are `@MainActor`. Delegate callbacks that arrive
  on another queue hop to the main actor explicitly.
- Long-running work uses structured `Task` / `async let`; the views own no
  timers. Polling loops are cancellable tasks owned by their coordinator.
- `@unchecked Sendable` is limited to two lock-guarded types:
  `DecisionLog` and `OnDevicePreferenceLearner` (both protect mutable state
  with `NSLock`). No coordinator or view model uses it. `nonisolated(unsafe)`
  is used only where an Apple completion handler is `@Sendable` but the
  framework guarantees main-thread delivery (`PhoneWatchSession`).
- Logging goes through `AppLog` (`Logger` + `OSSignposter`, privacy markers on
  names, stops and coordinates); `AppLog.map` and `mapSignposter` cover
  stop-plan and annotation work.

## Testing and CI

- 190 XCTest cases cover the timetable, planners, policy, walking routes,
  personalisation, Live Activity wiring, watch payloads, optional saved-place
  names, confirmed deletion, recent searches (72-hour boundary, dedupe, cap,
  persistence, history reset), transit data quality and the six Round 10
  coordinator characterization suites (widgets, saved places, location,
  realtime, trip lifecycle/navigation, directions planning/offers).
- 134 Swift Testing tests in 26 suites cover the realtime and trip coordinator
  units, the six Round 10 characterizations, heat/refresh/overlay policy, map
  camera logic, station layout/importance, picked-journey map scope, view models, recent-age formatting,
  trip presentation, storage-key uniqueness, trip reminder scheduling,
  localisation (including the stop-timing strings), annotation-view callout
  safety and the bundled privacy manifest.
- 16 XCUITests launch the app with `SKIP_LOCATION=1`: single search card,
  save with **Skip** and confirm deletion, the Round 7 map/saved-list
  interactions, and the Round 11 numbered-stop/stop-timing flows.
- The Python transit-data checks (`scripts/validate_transit_data.py` and the 18
  `unittest` regressions in `scripts/test_validate_transit_data.py`) run
  independently of Xcode.
- `scripts/lint.sh` runs SwiftLint with a small opt-in rule set (`force_cast`,
  `force_try`, `force_unwrapping`, `empty_count`, `empty_string`).
- `.github/workflows/ci.yml` generates the project, lints, runs unit + UI tests
  on the first available iPhone simulator and builds the watch scheme.

## Reports

Historical round reports live in `docs/reports/` (`REPORT.md` through
`REPORT13.md`). `docs/reports/REPORT12.md` records the Round 12 callout-crash
fix and stop-timing card work (with an erratum for its replaced reference
screenshots); `docs/reports/REPORT13.md` records the `opencode-refined`
final-build pass: privacy manifest, Italian/AX/localisation fixes, honest
screenshots, reduce-motion gates and verification.
