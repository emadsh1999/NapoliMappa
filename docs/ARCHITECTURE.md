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
| `HowToGoUITests` | iOS | One launch-level smoke test |

The Xcode project is generated from `project.yml` by XcodeGen. New Swift files
are picked up from the source directories, with a few model/storage files
shared explicitly with the widget and watch targets.

## Dependency direction

```
Views (MapScreen, DirectionsView, …)
        │  read state, call intents
        ▼
AppModel (@MainActor @Observable)
        │
        ├── PersonalisationService ── DecisionLog / PreferenceScorer
        ├── SavedPlacesStore ──────── App Group UserDefaults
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
`@State`; child views receive the same reference as `@Bindable` when they need
two-way bindings, or as a plain `let` when they only call intents.

`AppModel` is `@MainActor` and uses the Observation framework. Stored
properties that the UI reads are observable. Caches, task handles, timers and
the realtime snapshot are marked `@ObservationIgnored` so a poll does not
invalidate every view. `PersonalisationService` is also `@Observable`; its
`revision` counter is the invalidation signal for the non-observable
`DecisionLog`.

`AppModel` is still the orchestrator for map selection, directions sheets,
current-leg progress and Live Activity updates. The personalisation subsystem
has been extracted; the remaining large sections are candidates for a future
`DirectionsCoordinator` / `VehicleTracker` split, which needs characterization
tests first.

## Transit planning

1. `TransitStore` loads and indexes the bundled JSON once: stop → trips, route
   directions, shapes and a coarse spatial grid.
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
a route-cased polyline renderer and a coordinator that diffs annotations and
overlays between updates. The coordinator only adds/removes what changed, so a
15-second vehicle poll does not rebuild the map.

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
| Decision log | Application Support | JSON file (newest 2000) |
| Learned weights | Documents | JSON file |
| Personalisation switches | `UserDefaults` | Bool/Date |

The App Group is used only for data the widget or watch must read. The decision
log and learned model stay in the app container because no other target needs
them. `StorageKey` and `StorageGroup` centralise the strings.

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

## Concurrency rules

- The project builds with Swift 6 language mode and strict concurrency.
- UI models are `@MainActor`. Delegate callbacks that arrive on another queue
  hop to the main actor explicitly.
- Long-running work uses structured `Task` / `async let`; the views own no
  timers. Polling loops are cancellable tasks.
- `@unchecked Sendable` is audited per type: `TransitStore` is immutable after
  loading, `DecisionLog` and `OnDevicePreferenceLearner` guard mutable state
  with `NSLock`, and `PhoneWatchSession` / `NotificationDelegate` are confined
  to the main queue. `nonisolated(unsafe)` is used only where an Apple
  completion handler is `@Sendable` but the framework guarantees main-thread
  delivery.
- Logging goes through `AppLog` (`Logger` + `OSSignposter`, privacy markers on
  names, stops and coordinates).

## Testing and CI

- 124 XCTest cases cover the timetable, planners, policy, walking routes,
  personalisation, Live Activity wiring and watch payloads.
- 3 Swift Testing tests cover phase presentation, storage-key uniqueness and
  saved-place deep links. The framework is adopted incrementally.
- 1 XCUITest launches the app with `SKIP_LOCATION=1` and checks the map and
  search affordance.
- `scripts/lint.sh` runs SwiftLint with a small opt-in rule set (`force_cast`,
  `force_try`, `force_unwrapping`, `empty_count`, `empty_string`).
- `.github/workflows/ci.yml` generates the project, lints, runs unit + UI tests
  on the first available iPhone simulator and builds the watch scheme.
