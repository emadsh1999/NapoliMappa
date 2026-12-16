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
| `HowToGoUITests` | iOS | Launch-level UI tests: single search card, save with Skip, delete confirmation |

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
        
AppModel (@MainActor @Observable, orchestrator)
        ├── owns the three view models and injects them from MapScreen
        ├── PersonalisationService ── DecisionLog / PreferenceScorer
        ├── TransitStore ──────────── bundled GTFS JSON (immutable)
        ├── RoutePlanner / RaptorPlanner / SensibleRoutePolicy (pure)
        ├── WalkingRouter ─────────── MKDirections
        ├── LocationProvider ──────── CLLocationManager
        └── TripLiveActivityController / PhoneWatchSession
```

Lower layers never import SwiftUI or reach back into `AppModel`. The planner
types are pure functions over an immutable `TransitStore`, which is what makes
them safe to run concurrently and easy to test with a fixture timetable.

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

`AppModel` is still the orchestrator for map selection, directions sheets,
current-leg progress and Live Activity updates. Round 6 moved the search,
recent-search, saved-place and map-control state out of it (2,450 → 2,448
lines: the remaining methods are orchestration and forwarding for deep links,
widget/watch sync and the planner, not view state). A future
`DirectionsCoordinator` / `VehicleTracker` split remains open and needs
characterization tests first.

### View models

| Type | Owns | Persistence / side effects |
| --- | --- | --- |
| `SearchViewModel` | Search-card visibility, query, in-flight resolution guard, suggestions via `PlaceSearchModel`, recent-search list operations | Delegates to `RecentSearchesStore`; never navigates |
| `SavedPlacesViewModel` | Saved list, saved-places sheet visibility, pending optional name, pending delete confirmation, rename/move helpers, bookmark decision | Wraps `SavedPlacesController`; `onPlacesChanged` tells `AppModel` to refresh widgets and publish to the watch |
| `MapControlsModel` | `is3D` and `MapLayerOption` style, localised toggle labels | App-container `UserDefaults` keys `StorageKey.mapIs3D` / `StorageKey.mapStyle` |

The view models are `@MainActor @Observable`, contain no `@unchecked Sendable`
types and depend on injected defaults/clock so tests run deterministically.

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
  kept. The search card swipes to delete, clears with confirmation, and
  Settings documents the retention. `deletePersonalisationHistory()` clears the
  recents as well as the decision log and travel history.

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
  the 15-second vehicle poll does not rebuild the plan. The plan is compared
  before touching annotations; `StationAnnotationView` adds clustering,
  `displayPriority`, `clusteringIdentifier`, zoom-based labels and transfer
  walk labels. Faint rail lines are always drawn as base overlays.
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
`@concurrent` entry point. `AppModel` awaits it on a `Task`, checks
`LatestRequestGate`, and discards stale results. A new directions request
cancels the previous task.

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
| Saved places | App Group `UserDefaults` | Codable JSON |
| Last-known location | App Group `UserDefaults` | Codable JSON |
| Recent searches | App-container `UserDefaults` (not App Group) | Codable JSON, max 30, 72 h |
| Map 2D/3D and layer | App-container `UserDefaults` | Bool / raw string |
| Decision log | Application Support | JSON file (newest 2000) |
| Learned weights | Documents | JSON file |
| Personalisation switches | `UserDefaults` | Bool/Date |

The App Group is used only for data the widget or watch must read. Recent
searches, the decision log and learned model stay in the app container because
no other target needs them. `StorageKey` and `StorageGroup` centralise the
strings.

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
recents, map controls, station labels, glass accessibility labels and Settings
notes, and `LocalizationTests` checks the compiled Italian `.lproj` bundle in
the test host.

## Concurrency rules

- The project builds with Swift 6 language mode and strict concurrency.
- UI models are `@MainActor`. Delegate callbacks that arrive on another queue
  hop to the main actor explicitly.
- Long-running work uses structured `Task` / `async let`; the views own no
  timers. Polling loops are cancellable tasks.
- `@unchecked Sendable` is audited per type (7 types, unchanged in Round 6):
  `TransitStore` is immutable after loading, `DecisionLog` and
  `OnDevicePreferenceLearner`/`PreferenceScorer`/`TravelHistory` guard mutable
  state with locks, and `PhoneWatchSession` / `NotificationDelegate` are
  confined to the main queue. `nonisolated(unsafe)` is used only where an Apple
  completion handler is `@Sendable` but the framework guarantees main-thread
  delivery.
- Logging goes through `AppLog` (`Logger` + `OSSignposter`, privacy markers on
  names, stops and coordinates); Step 5 added `AppLog.map` and
  `mapSignposter` for stop-plan and annotation work.

## Testing and CI

- 134 XCTest cases cover the timetable, planners, policy, walking routes,
  personalisation, Live Activity wiring, watch payloads, optional saved-place
  names, confirmed deletion and recent searches (72-hour boundary, dedupe, cap,
  persistence, Delete my history).
- 26 Swift Testing tests in 6 suites cover phase presentation, storage-key
  uniqueness, saved-place deep links, the map camera helper, station/stop
  selection and stop-plan stability, the three Round 6 view models, and Italian
  localisation of the new strings.
- 2 XCUITests launch the app with `SKIP_LOCATION=1`: one checks the map and the
  single search card; the other searches a stop, saves it with **Skip**, then
  asserts the delete confirmation dialog and confirms removal.
- `scripts/lint.sh` runs SwiftLint with a small opt-in rule set (`force_cast`,
  `force_try`, `force_unwrapping`, `empty_count`, `empty_string`).
- `.github/workflows/ci.yml` generates the project, lints, runs unit + UI tests
  on the first available iPhone simulator and builds the watch scheme.
