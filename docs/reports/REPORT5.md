# Round 5 — code quality and modern Apple APIs

Branch: `opencode-round5`, based on `opencode-round4` (`2fc5b13`).
`main` stays untouched at `bbcb713`.

This round is a pure refactor except where accessibility, localisation and
tooling necessarily touch the UI or repository. No product behaviour was meant
to change. One observation regression introduced by the refactor was found and
fixed in its own commit with a test.

## Baseline (before Step 1)

| Metric | Value |
| --- | --- |
| XCTest cases | 121, 0 failures |
| Swift compiler warnings | 0 |
| Swift files | 70 |
| Swift lines | 17,674 |
| `AppModel.swift` | 2,517 lines |
| `MapScreen.swift` | 781 lines |
| `TransitStore.swift` | 770 lines |
| `RoutePlanner.swift` | 766 lines |
| `DirectionsView.swift` | 762 lines |

## Steps

Every step generated the project with XcodeGen, built, ran the full test suite
and produced 0 Swift compiler warnings. The only warnings in a clean build are
two `appintentsmetadataprocessor` notices emitted by Xcode because the app and
widget do not link AppIntents; they are tool notices, not source warnings.

| Step | Commit | Change | Tests after | Compiler warnings |
| --- | --- | --- | --- | --- |
| 1 | `ded5bda` | Swift 6 language mode, structured logging, signposts | 121 | 0 |
| 2 | `b5af8b9` | Observation (`@Observable`, `@State`, `@Bindable`) | 121 | 0 |
| 3 | `93718d2` | Extract `PersonalisationService` from `AppModel` | 121 | 0 |
| 4 | `c278325` | Replace timers/detached tasks with structured concurrency | 123 | 0 |
| 5 | `5c17a7c` | Evaluate MapKit, split the polyline renderer | 123 | 0 |
| 6 | `a2dc60f` | Accessibility, previews, localisation, split journey rows | 123 | 0 |
| 7 | `0086b1e` | Centralise storage keys, remove force unwraps | 123 | 0 |
| 8 | `3a0988e` | Modern widget/watch container APIs | 123 | 0 |
| 9 | `88f3c06` | Swift Testing, UI smoke test, SwiftLint, CI | 127 | 0 |
| fix | `8589d70` | Fix personalisation observation invalidation (+1 test) | 128 | 0 |
| 10 | this commit | `docs/ARCHITECTURE.md`, README alignment, this report | 128 | 0 |

Test counts are XCTest only through Step 8. Step 9 added 3 Swift Testing tests
and 1 XCUITest; the final total is **124 XCTest + 3 Swift Testing + 1 UI = 128**.

### Step 1 — Swift 6, logging and signposts

- Set `SWIFT_VERSION: "6.0"`, `ENABLE_USER_SCRIPT_SANDBOXING: YES` and
  `SWIFT_EMIT_LOC_STRINGS: YES`.
- Added `AppLog` with a `Logger` and `OSSignposter`. Replaced every production
  `print(` with structured logging; names, stop ids and coordinates are
  `privacy: .private`.
- Added signpost intervals around timetable planning, walking-route resolution
  and store loading.
- Made the narrow delegate bridges explicit about their concurrency contract
  (`NotificationDelegate`, `PhoneWatchSession`, `PlaceSearchModel`).

Failure and response: the first Swift 6 build rejected `AppModel.deinit`
accessing the non-Sendable `Timer`. The `deinit` was removed; Step 4 then
replaced the timers entirely, which is the correct fix rather than an
`@unchecked` escape hatch.

### Step 2 — Observation

- Converted `AppModel`, `PlaceSearchModel` and `WatchSessionModel` from
  `ObservableObject`/`@Published` to `@Observable`.
- `@StateObject` became `@State`; `@ObservedObject` became `@Bindable` or a
  plain `let` where the view only reads.
- Marked caches, task handles, timers, the realtime snapshot and other
  non-UI state `@ObservationIgnored` so a poll does not invalidate the map.
- The map coordinator still diffs annotations, so the 15 s poll does not rebuild
  the map.

### Step 3 — Split `AppModel`

- Added `PersonalisationService` (decision log, scorer, training, revision) and
  moved the personalisation recording/training block out of `AppModel`.
- `AppModel` now forwards counts/settings and calls `rerankTransitJourneys()`.
- Build failures fixed within the step: a missing `CoreLocation` import and a
  `lastLoggedJourneyID` reference, replaced by
  `PersonalisationService.prepareForNewList()`.

Judgement call: this is a partial split. `AppModel` is still the coordinator for
map selection, directions, current-leg progress and Live Activity. Extracting
those needs characterization tests for the sheet/trip state machine; doing it
blind would mix a large behavioural risk into a refactor round.

### Step 4 — Structured concurrency

- Replaced `Timer`-based refresh/waiting with cancellable `Task` loops and
  `Task.sleep`.
- Added a cancellable `directionsTask`; starting a new plan cancels the old one.
- Added `LatestRequestGate` to reject out-of-order results, plus two tests:
  an older request cannot win, and cancelling a polling task stops the work.
- Added `@concurrent` planner entry points (`planConcurrently`,
  `trainOffMain`) so CPU-bound work runs on the generic executor without
  `Task.detached`.
- Fixed the one new warning (unused training result) before committing.

### Step 5 — MapKit evaluation

- Evaluated SwiftUI `Map` versus the existing `MKMapView` bridge. The app needs
  custom annotation views, a cased polyline renderer and annotation/overlay
  diffing, so the bridge stays.
- Split `TransitPolylineRenderer` into its own file and set
  `preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)`.
- Measured/observed scope: no new per-poll map reconstruction; the coordinator
  only diffs changed annotations and overlays.
- Apple marks `CLGeocoder` and `MKMapItem.placemark` deprecated in iOS 26. Their
  replacements (`MKReverseGeocodingRequest`, `MKMapItem(location:address:)`)
  are iOS 26-only. The deployment target is iOS 17, so the old calls stay; see
  “Found, not fixed”.

### Step 6 — SwiftUI, accessibility, localisation, previews

- Raised the round header buttons from 38 pt to the 44 pt minimum target.
- Added a map accessibility label/identifier and journey-row VoiceOver labels
  that read departure, arrival, duration, walking, waiting and line badges.
- Split `TransitJourneyRow` and `TransitItinerary` out of `DirectionsView`
  (`DirectionsView.swift` 762 → 404 lines).
- Added previews for Settings, Saved Places and the main screens.
- Added `Resources/Localizable.xcstrings` with Italian translations for the
  user-facing strings touched by this work.
- Fixed a duplicate accessibility helper that the first extraction introduced.

### Step 7 — Storage and force unwraps

- Added `StorageKey`/`StorageGroup` and replaced every persisted string literal
  in the app, widget and watch-shared code.
- Removed the URL force unwraps from the realtime client, Live Activity deep
  link and widget deep link.
- The SwiftLint pass in Step 9 then removed the remaining production force
  unwraps (see below).

### Step 8 — Widgets, Live Activity and watch

- Widget: kept `containerBackground(for: .widget)` and added
  `contentMarginsDisabled()` so the MapKit snapshot fills the family instead of
  being inset by iOS 17's default widget margins.
- Watch: added `containerBackground(.background, for: .navigation)` to both
  watchOS 10 screens.
- Live Activity was already on the modern path: `ActivityContent`, `staleDate`,
  `ActivityConfiguration`, lock-screen and Dynamic Island presentations,
  `activityBackgroundTint` and the trip deep link. No rewrite was needed.
- Verified both the iOS scheme and the `HowToGoWatch` scheme build with 0
  compiler warnings.

### Step 9 — Swift Testing, UI test, lint and CI

- Added `Tests/ModernSwiftTestingTests.swift`: 3 Swift Testing tests covering
  every trip phase's presentation, storage-key uniqueness and saved-place deep
  links. XCTest is kept alongside; rewriting 121 passing tests would add risk
  without product value.
- Added `UITests/MapSmokeUITests.swift` and the `HowToGoUITests` target. It
  launches with `SKIP_LOCATION=1` and checks the map and search affordance.
- Added `.swiftlint.yml` and `scripts/lint.sh`. The rule set is deliberately
  small: `force_cast`, `force_try`, `force_unwrapping`, `empty_count`,
  `empty_string`. To make it pass, 16 production force unwraps were replaced by
  `map`/optional binding and one `count > 0` by `!isEmpty`.
- Added `.github/workflows/ci.yml`: generates the project, lints, resolves the
  first available iPhone simulator, runs unit + UI tests and builds the watch
  scheme.
- Local note: SwiftLint 0.65.1 needs `DYLD_FRAMEWORK_PATH` pointed at the Xcode
  toolchain's `sourcekitdInProc.framework` on this machine. `scripts/lint.sh`
  handles that and is harmless in CI.

### Fix — personalisation observation invalidation

Step 3 missed one behavioural detail: `AppModel.personalisationRevision` was
left as a stored `0`, while the service had its own revision counter. The
Settings and directions summaries therefore would not redraw when a setting or
decision changed.

- Made `personalisationRevision` read the service revision.
- Made the enabled/count/learning getters read that revision, so Observation
  registers the dependency even though `DecisionLog` itself is not observable.
- Added `PersonalisationObservationTests`, which uses
  `withObservationTracking` and fails without the fix.
- Committed separately (`8589d70`) from the refactor steps.

### Step 10 — Documentation and final verification

- Added `docs/ARCHITECTURE.md`: targets, dependency direction, startup/state,
  planning, MapKit boundary, persistence, widgets/watch, concurrency rules,
  testing and known limits.
- Updated the README's planner description (`@concurrent` instead of a detached
  task) and project layout.
- Ran a clean build and test, the lint script, and the watch build.

## Required-area checklist

| Area | Status |
| --- | --- |
| Swift 6 / strict concurrency | Done: Swift 6 mode, 0 compiler warnings, audited `@unchecked Sendable` |
| `@Observable` | Done for all three view models |
| Split `AppModel` | Partial: `PersonalisationService` extracted; remaining coordinator documented |
| Structured concurrency | Done: cancellable tasks, `@concurrent`, request gate |
| Native MapKit evaluation | Done: `MKMapView` kept deliberately; renderer split |
| SwiftUI cleanup / accessibility / localisation / previews | Done |
| Persistence decision | Documented: App Group `UserDefaults` for shared data, app-container JSON for the log/model |
| Modern widgets / Live Activity / Watch | Done: container APIs, `ActivityContent` already modern, watchOS 10 backgrounds |
| Swift Testing / UI tests / lint / CI | Done |
| `docs/ARCHITECTURE.md` | Done |
| Final verification | Done (below) |

## Found, not fixed

1. **`CLGeocoder` and `MKMapItem.placemark` are deprecated in iOS 26.**
   The replacements are iOS 26-only, while the app supports iOS 17. They remain
   at `WalkingRouter.crossesWater` and `PlaceSearchModel.resolve`.
2. **`MKMapSnapshotter` has no async import.** Widget snapshots still use a
   completion handler wrapped in `withCheckedContinuation`; this is the only
   API available at the deployment target.
3. **`AppModel` is still ~2,450 lines.** The personalisation boundary is
   extracted, but a directions coordinator and a vehicle tracker remain future
   work and need characterization tests.
4. **Swift Testing is incremental.** All 124 XCTest cases were not migrated.
5. **The UI suite is one smoke test.** It guards launch/accessibility wiring,
   not the full journey flow.
6. **The GitHub workflow has not run on GitHub yet.** It is committed and its
   commands were exercised locally.

## Judgement calls

- Keep the `MKMapView` bridge: SwiftUI `Map` cannot express the custom cased
  polyline renderer and annotation diffing without losing behaviour.
- Keep XCTest alongside Swift Testing for this round.
- Keep `@unchecked Sendable` only where audited: immutable store, lock-guarded
  log/learner, and main-queue-confined delegates.
- Use `contentMarginsDisabled()` on the widget: the map is intended to be the
  background, and the pre-iOS-17 layout was full-bleed.
- Store shared data in the App Group only; keep the decision log and learned
  model in the app container because no extension reads them. No database was
  added for data this small.
- Fix the personalisation observation regression in a separate commit with a
  test rather than hiding it inside Step 3.

## Final verification

Environment: Xcode 26.3 (Swift 6.4.2), iPhone 18 Pro simulator
`D2500FA1-EF95-4868-9585-82FC12DAC0E3`, watch simulator
`3662207C-D05E-4615-85F8-9505F99075F0`.

```
xcodegen generate                                   # exit 0
./scripts/lint.sh                                   # exit 0, no violations
xcodebuild ... clean test                           # TEST SUCCEEDED
  XCTest:         Executed 124 tests, with 0 failures
  Swift Testing:  Test run with 3 tests in 2 suites passed
  XCUITest:       Executed 1 test, with 0 failures
  total:          128 tests
xcodebuild ... -scheme HowToGoWatch build           # exit 0
```

Compiler warnings: 0. Xcode emits two `appintentsmetadataprocessor` notices
(“Metadata extraction skipped, no AppIntents.framework dependency found”) that
are not source warnings and were present before this round's code changes.

Final size: 82 Swift files / 18,530 lines including tests and UI tests;
production sources are 14,172 lines. `AppModel.swift` is 2,450 lines (from
2,517), `DirectionsView.swift` is 404 (from 762), and
`TransitMapView.swift` is 444 (from 781).

## Push

Only `opencode-round5` is pushed. `main` remains at `bbcb713` and is never
pushed by this round.
