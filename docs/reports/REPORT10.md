# Round 10 — AppModel split and repository tidy-up

**Branch:** `opencode-round10` (from `opencode-round9` at `ce2e244`)

## Proposed grouping (written before moving code)

`Sources/Features/AppModel.swift` is 2,938 lines. Reading it by responsibility
gives these seams, to be extracted in this order:

1. **Widget publishing** (`makeWidgetPayload`, `publishWidgetPayload`,
   `lastPublishedWidgetPayload` duplicate suppression, `WidgetCenter` reload) →
   `WidgetPublishingCoordinator` (`@MainActor`, owned by `AppModel`, explicit
   inputs, no reference back to `AppModel`).
2. **Saved places and recents glue** (pin drop/naming, saved-place route request,
   saved-places sheet opening, `howtogo://route?saved=<id>` deep links) →
   `SavedPlacesCoordinator` that orchestrates the existing
   `SavedPlacesViewModel` / `SavedPlacesController` rather than duplicating
   saved-place state; recent-search state stays in `SearchViewModel` /
   `RecentSearchesStore`.
3. **Location policy** (idle/foreground/trip tracking calls, scene-active
   handling, location-fix handling, significant-move widget refresh, place-card
   distance/walk text, location timeout, provider callback wiring) →
   `LocationTrackingCoordinator` owning the `LocationProvider` and a weak
   `AppModel` reference for the observable model state it updates.
4. **Realtime polling and vehicle matching** (timetable/live vehicle rebuild,
   journey vehicle append, next-arrival resolution, ANM shape matching, rerank
   signature) → existing `RealtimeCoordinator`, extended with pure matching
   helpers and explicit inputs; `AppModel` keeps its observable fields and
   forwards.
5. **Trip lifecycle and navigation** (start/end trip, current-leg progress,
   navigation vehicle snapshot, off-route rerouting, missed-bus next departure,
   Live Activity/reminder scheduling and focus-vehicle sync) → existing
   `TripCoordinator`, using explicit dependencies and characterization tests for
   start, next leg, missed bus, off-route, arrival and end trip before moving.
6. **Directions and journey planning glue** (planning requests, walking
   refinement, ranking/order, selection/overlay building) → only if steps 1–5
   stay clean and the line target is not already met; this is kept last because
   it carries the highest regression risk.

Rules for every extraction: tests pinning current `AppModel` behaviour are
written first and run green; code moves with the same logic, names and comments
where possible; public `AppModel` property/method names do not change; no new
singletons, no `@unchecked Sendable`; after each commit run `xcodegen generate`,
lint, full unit + UI tests and app/widget/Watch builds.

## Extraction log

### 1. Widget publishing → `WidgetPublishingCoordinator`

- **Characterization tests first:** `Tests/WidgetPublishingCharacterizationTests.swift`
  (3 tests): forced publish writes the payload, identical content is
  suppressed, a saved-place change publishes again, a recorded shared location
  is preferred, and the coordinator only saves/reloads on change or force.
  Ran green before the move (`Test run with 3 tests in 1 suite passed`).
- **Moved:** `makeWidgetPayload(at:)`, `publishWidgetPayload(force:)`,
  `lastPublishedWidgetPayload` duplicate suppression and the
  `WidgetPayloadStore.save`/`WidgetCenter.shared.reloadAllTimelines()` side
  effects into `Sources/Features/WidgetPublishingCoordinator.swift` (`@MainActor`,
  explicit state inputs, injectable save/reload closures for tests).
  `AppModel` keeps the `publishWidgetPayload(force:)` signature and forwards.
- **New line count:** `AppModel.swift` 2,938 → 2,910; new coordinator 82 lines.
- **Verification after move/commit:**
  - `xcodegen generate`: project regenerated.
  - `./scripts/lint.sh`: exit 0.
  - Full tests: `Executed 190 tests, with 0 failures`; `Test run with 71
    tests in 13 suites passed`; `Executed 14 tests, with 0 failures`; `**
    TEST SUCCEEDED **`.
  - App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`;
    Watch build: `** BUILD SUCCEEDED **`.
  - Compiler warnings: 0 (only the pre-existing `appintentsmetadataprocessor`
    metadata-skip note).
- **Commit:** `6df4498` (Round 10: extract WidgetPublishingCoordinator with characterization tests).

### 2. Saved places/recents glue → `SavedPlacesCoordinator`

- **Characterization tests first:** `Tests/SavedPlacesCharacterizationTests.swift`
  (3 tests): a saved-place deep link routes through the destination flow,
  closes the saved list and increments `mapFocusToken`; a deep link to a
  deleted place opens the saved list; unrelated URLs and trip links without a
  journey are rejected; opening saved places closes the search card and picker.
  Ran green before the move (`Test run with 3 tests in 1 suite passed`).
- **Moved:** dropped-pin reverse geocoding, saved-place routing via
  `SavedPlace.routePlace`, deep-link dispatch (`SavedPlaceLink`,
  `TripActivityLink`), watch route-place resolution and demo saved-place
  seeding into `Sources/Features/SavedPlacesCoordinator.swift`. No new
  saved-place state: the coordinator wraps the existing
  `SavedPlacesViewModel`/`SavedPlacesController` and calls back into `AppModel`
  through weak closures. `AppModel` keeps `openSavedPlaces`, `dropPin`,
  `route(to:)` and `handleDeepLink` signatures.
- **New line count:** `AppModel.swift` 2,910 → 2,862; new coordinator 108 lines.
- **Verification after move/commit:**
  - `xcodegen generate`: project regenerated.
  - `./scripts/lint.sh`: exit 0.
  - Full tests: `Executed 190 tests, with 0 failures`; `Test run with 74
    tests in 14 suites passed`; `Executed 14 tests, with 0 failures`; `**
    TEST SUCCEEDED **`; compiler warnings 0.
  - App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`;
    Watch build: `** BUILD SUCCEEDED **`.
- **Commit:** `1130e76` (Round 10: extract SavedPlacesCoordinator with characterization tests).

### 3. Location policy → `LocationTrackingCoordinator`

- **Characterization tests first:** `Tests/LocationTrackingCharacterizationTests.swift`
  (3 tests): the preview model exposes the demo fix, accuracy, retained
  coordinate and recenter token; recentering without a displayed fix keeps the
  retained position; scene-phase toggles keep the demo fix and are idempotent.
  Ran green before the move (`Test run with 3 tests in 1 suite passed`).
- **Moved:** the `LocationProvider` lifecycle and its update/authorization/
  failure callbacks, observable location state (`userCoordinate`,
  `retainedUserCoordinate`, `userHorizontalAccuracy`, `userCourse`,
  `locationState`), scene-active foreground tracking, the 12 s fix timeout,
  `SharedLocationStore.record` and the significant-move/needs-first-location
  widget publish trigger into `Sources/Features/LocationTrackingCoordinator.swift`.
  `LocationProvider` conforms to a small `LocationProviding` protocol so tests
  can inject a fake. `AppModel` forwards the same public properties and keeps
  refresh/re-planing via weak closures; trip tracking calls stay explicit.
- **New line count:** `AppModel.swift` 2,862 → 2,814; new coordinator 163 lines.
- **Verification after move/commit:**
  - Focused: `LocationTrackingCharacterizationTests` (3), `UserLocationMarkerTests`
    (9 XCTest) and `HeatPolicyTests` (8 Swift Testing) green.
  - `./scripts/lint.sh`: exit 0.
  - Full tests: `Executed 190 tests, with 0 failures`; `Test run with 77
    tests in 15 suites passed`; `Executed 14 tests, with 0 failures`; `**
    TEST SUCCEEDED **`; compiler warnings 0.
  - App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`;
    Watch build: `** BUILD SUCCEEDED **`.
- **Commit:** `2c19b51` (Round 10: extract LocationTrackingCoordinator with characterization tests).

### 4. Realtime polling/vehicle matching → `RealtimeCoordinator`

- **Characterization tests first:** `Tests/RealtimeCharacterizationTests.swift`
  (5 tests): reranking keeps existing row order and the selected journey id;
  without a snapshot no live arrival is claimed; a move-to-top rerank keeps
  every option; the preview model exposes its simulated vehicles, live feed
  status and next arrival; clearing the selection drops vehicles, next arrival
  and live feed status. Ran green before the move (`Test run with 5 tests in 1
  suite passed`).
- **Moved:** vehicle rebuild from live/timetable data, per-journey live vehicle
  append, next-arrival resolution with realtime delays, ANM shape matching, the
  rerank signature, the connection status update and the refresh-loop timer
  into `Sources/Features/RealtimeCoordinator.swift`. The coordinator is now
  `@Observable` only for `vehicles`, `feedStatus` and `nextArrivalDate`; the
  snapshot and poll/refresh tasks stay `@ObservationIgnored`. `AppModel`
  forwards those public properties and keeps its polling completion glue.
- **New line count:** `AppModel.swift` 2,814 → 2,591; `RealtimeCoordinator.swift`
  321 → 631 lines.
- **Verification after move/commit:**
  - Focused: `RealtimeCharacterizationTests` (5), `RealtimeCoordinatorTests`
    (6) and `HeatPolicyTests` (8) green.
  - `./scripts/lint.sh`: exit 0.
  - Full tests: `Executed 190 tests, with 0 failures`; `Test run with 82
    tests in 16 suites passed`; `Executed 14 tests, with 0 failures`; `**
    TEST SUCCEEDED **`; compiler warnings 0.
  - App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`;
    Watch build: `** BUILD SUCCEEDED **`.
- **Commit:** `f15247f` (Round 10: extend RealtimeCoordinator with vehicle matching and refresh loop).

### 5. Trip lifecycle/navigation → `TripCoordinator`

- **Characterization tests first:** `Tests/TripCharacterizationTests.swift`
  (7 tests): preview starts idle with no trip progress; waiting toggles
  `isWaiting`/avatar tired state; idle stop/end/next-departure calls are
  no-ops; a trip starts, boards, arrives and ends with the expected focus,
  ride and Live Activity/reminder state; a two-ride journey advances focus to
  the second leg; a missed bus raises the offer and `useNextDeparture()`
  resumes tracking; an off-route walker asks the coordinator for one walking
  reroute to the leg destination and throttles repeats for 15 s. Ran green
  before the move and again after the off-route extraction.
- **Moved:** trip start/end, waiting toggle, ride tracking, next-departure
  handling, Live Activity payload/refresh/end, reminder permission/scheduling/
  cancellation, focus-vehicle sync, nearest-vehicle/distance/navigation
  vehicle snapshot, leg-change reconciliation and off-route walking reroute
  scheduling into `Sources/Features/TripCoordinator.swift` (`@MainActor
  @Observable`). Observable trip state moved with it and `AppModel` forwards
  `isWaiting`, `avatarTired`, `isRiding`, `focusVehicleID`, `tripProgress`,
  `tripNavigator`, `navigationInstruction`. The coordinator holds no
  `AppModel` reference: explicit closures wired once in `AppModel.init` cover
  model actions, and an injected optional `walkingRoute` closure keeps
  off-route routing testable (defaulting to `WalkingRouter.shared.route`).
  `AppModel` keeps `applyWalkingReroute` and `walkingRouteCache`, and the
  coordinator invokes the callback so route/overlay/rerank/refresh behavior is
  unchanged. `CoordinatorTests` callers remain valid via the default
  `store: TransitStore = .shared` initializer argument.
- **New line count:** `AppModel.swift` 2,591 → 2,225; `TripCoordinator.swift`
  249 → 782; new characterization test file 452 lines (7 tests).
- **Verification after move/commit:**
  - Focused: `TripCharacterizationTests` (7) green; preliminary full run
    `Executed 190 tests, with 0 failures`; `Test run with 88 tests in 17 suites
    passed`; `Executed 14 tests, with 0 failures`; `** TEST SUCCEEDED **`.
  - `./scripts/lint.sh`: exit 0.
  - Final full tests: `Executed 190 tests, with 0 failures`; `Test run with 89
    tests in 17 suites passed`; `Executed 14 tests, with 0 failures`; `**
    TEST SUCCEEDED **`; compiler warnings 0.
  - App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`;
    Watch build: `** BUILD SUCCEEDED **`.
- **Commit:** `bd20cae` (Round 10: extract TripCoordinator trip lifecycle and navigation with characterization tests).

### 6. Directions/journey planning glue → `DirectionsCoordinator`

- **Characterization tests first:** `Tests/DirectionsCharacterizationTests.swift`
  (6 tests): preview exposes a selected journey and its overlay; selecting a
  route plan installs its overlay and clears the transit selection; previewing a
  journey focuses its first ride and rebuilds the overlay; focusing the second
  ride updates focus fields and the overlay; planning transit directions fills
  the list and previews a journey; applying and clearing a route selection resets
  directions and selection fields. Ran green before the move (`Test run with 6
  tests in 1 suite passed`) and again after the move.
- **Moved:** request gating and planning, walk/bike/car route plans, preview
  journey, walking-leg resolution/refinement, overlay building, walking reroute,
  journey decision context, `selectRoutePlan`, `applySelection`/`clearSelection`,
  and destination-offer ranking/trip recording into
  `Sources/Features/DirectionsCoordinator.swift` (`@MainActor @Observable`).
  Observable directions state is owned by the coordinator and forwarded by
  `AppModel`; explicit closures wired in `AppModel.init` cover search close,
  selection fields, realtime reset, ride state and picker state, so the
  coordinator keeps no back-reference to `AppModel`. `AppModel` retains the same
  public property and method names and forwards them.
- **New line count:** `AppModel.swift` 2,225 → 1,757 (first move 2,225 → 1,865,
  then selection/preview and destination-offer moves); new coordinator 716
  lines; new characterization test file 289 lines (6 tests).
- **Verification after move/commit:**
  - Focused: `DirectionsCharacterizationTests` (6 tests) green after each move
    step; `./scripts/lint.sh`: exit 0.
  - Full tests: `Executed 190 tests, with 0 failures`; `Test run with 95 tests
    in 18 suites passed`; `Executed 14 tests, with 0 failures`; `** TEST
    SUCCEEDED **`; compiler warnings 0.
  - App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`;
    Watch build: `** BUILD SUCCEEDED **`; compiler warnings 0 in each.
- **Commit:** `3fe4dfc` (Round 10: extract DirectionsCoordinator directions planning and offers with characterization tests).

## Repository tidy-up

- **Reports moved:** `git mv` moved `REPORT.md`, `REPORT2.md` … `REPORT10.md`
  into `docs/reports/` with the same file names; repository root no longer has
  round reports. The only link to a report (`README.md` → `REPORT.md`) now points
  to `docs/reports/REPORT.md`. Checked all markdown links: screenshot links in
  `README.md` still resolve, and no report referenced another report by path.
- **README:** updated the feature list (modular state ownership and the six
  coordinators; 190 XCTest, 95 Swift Testing tests in 18 suites, 14 XCUITests;
  bundle/trip counts 23,042 trips including 121 display-only Line 2 trips and
  8.3 MiB bundle); added `xcodegen generate`, `./scripts/lint.sh`,
  `CODE_SIGNING_ALLOWED=NO` and the Python validator/unittest commands to the
  tests section; strengthened the BusOne personal-use/non-commercial note with
  the no-query-parameters/body rule and privacy-update requirement; refreshed
  the project layout (coordinators and `docs/reports/`); added the Round 10
  roadmap line.
- **`docs/ARCHITECTURE.md`:** refreshed targets table; dependency diagram now
  shows the six coordinators owned by `AppModel` (1,757 lines); added a
  coordinators ownership table and a data-flow section (location, realtime,
  directions, trip, widget/watch); updated state ownership to remove the stale
  Round 6 note and open `DirectionsCoordinator`/`VehicleTracker` TODO; added
  the source layout; corrected concurrency facts (`@unchecked Sendable` is two
  lock-guarded types, `DecisionLog` and `OnDevicePreferenceLearner`; only
  `PhoneWatchSession` uses one `nonisolated(unsafe)` handler); replaced stale
  test counts (134 XCTest / 26 Swift Testing / 2 XCUITests) with 190 XCTest /
  95 Swift Testing in 18 suites / 14 XCUITests plus Python and CI notes; added
  a Reports pointer.
- **`docs/PRIVACY.md`:** updated the date to 20 December 2026 and recorded that
  the Round 10 coordinator split is an on-device refactor with no data-flow
  change. Cross-checked against `PrivacyView` (location, App Group sharing,
  recent-search retention, local notifications/Live Activities/widgets, BusOne
  request/headers and MapKit text) — no mismatch found.
- **`docs/DATA-QUALITY.md`:** added current-status note: `napoli_transit.json`
  and `route_overrides.json` unchanged, validator `PASS (0 errors, 38
  warnings, 18 info)` and 18 Python tests passing; Swift data-quality tests are
  part of the 190 XCTest suite.
- **`.gitignore`:** added `build*/`, `.build/` and `*.xcresult/` alongside the
  existing `build/`, `DerivedData/`, `*.xcuserstate` and `xcuserdata/`. The
  untracked verification directories (`build`, `build-app`, `build-watch`,
  `build-widget`) were deleted and no build output is committed.
- **Warnings / TODOs:** searched `Sources`, `Tests`, `WatchApp`, `UITests` and
  `scripts` for `TODO`, `FIXME`, `XXX`, `HACK`, "unused" and "never used";
  no stale completed TODO/FIXME remained. Removed the unused `firstID` local in
  `UITests/Round8UITests.swift`, moved its simulated-location setup/teardown
  into async `MainActor` blocks, and marked the three `walkHeadlineText` test
  methods `@MainActor` (`WalkingRouterTests` one, `WalkingLegsTests` two) so
  the test target compiles without actor-isolation/no-usage warnings. No test
  assertions were changed or removed. App, widget, Watch and test builds then
  compile with 0 compiler warnings.
- **Docs size / images:** `docs/` excluding `docs/reports/` is about 876 KB
  (screenshots included; largest image `shot-journey.jpg` at 145 KB); total
  `docs/` including `docs/reports/` is 1.2 MB, under the 2 MB budget. No new
  images were added.
- **Final verification (tidy-up tree):**
  - `xcodegen generate`: regenerated project with no tracked project changes.
  - `./scripts/lint.sh`: exit 0.
  - Full tests: `Executed 190 tests, with 0 failures`; `Test run with 95 tests
    in 18 suites passed`; `Executed 14 tests, with 0 failures`; `** TEST
    SUCCEEDED **`; compiler warnings 0 (clean rebuild after the test-warning
    fixes; the earlier clean run exposed the pre-existing test-target warnings
    that were then fixed).
  - App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`;
    Watch build: `** BUILD SUCCEEDED **`; compiler warnings 0 (each fresh build
    logs only the pre-existing `appintentsmetadataprocessor` "Metadata
    extraction skipped, no AppIntents.framework dependency found" note).
  - Transit data: `python3 scripts/validate_transit_data.py` →
    `RESULT: PASS (0 errors, 38 warnings)`; `python3 -m unittest
    scripts/test_validate_transit_data.py -v` → `Ran 18 tests ... OK`.
- **Commit:** repository tidy-up commit (this report was moved in it; the six
  extraction commits are `6df4498`, `1130e76`, `2c19b51`, `f15247f`, `bd20cae`,
  `3fe4dfc`).

## Items left in place

- `AppModel` still owns cross-coordinator wiring, scene/lifecycle handling,
  watch sync, notification glue, saved-place view-model orchestration and public
  forwarding; it is 1,757 lines, under the 1,800-line target, so no further
  coordinator split was made.
- `RoutePlanner` (older direct-line fallback) stays because the planner still
  uses it; not dead code.
- The existing lock-guarded `@unchecked Sendable` types (`DecisionLog`,
  `OnDevicePreferenceLearner`) were left unchanged; they are not touched by this
  refactor and remain audited in `docs/ARCHITECTURE.md`.
- Historical reports were moved byte-for-byte (only their path changed); their
  old Round-specific counts and wording were not rewritten.
- `Resources/napoli_transit.json`, `Resources/route_overrides.json`,
  `Resources/Localizable.xcstrings`, entitlements, `Info.plist` and the
  screenshots were not changed.
- No dependency, SDK or deployment-target changes.

## Needs a decision

- Whether to stop at the under-1,800-line `AppModel` (1,757 lines, test target
  met) or continue splitting the remaining cross-coordinator/notification/watch
  glue in a future round. This round stops here because the required line target
  is met and seams 1–6 preserve behaviour with characterization coverage.
- Whether to keep the older `RoutePlanner` direct-line fallback or retire it in
  a future planner round; removing it would change route results and needs a
  separate characterization/acceptance decision.
- Public-release settings (BusOne agreement, signing/notarization, real-device
  QA) remain a product decision and were not attempted.

## Not verified

- Physical device: no real Lock Screen/Dynamic Island, GPS/background location,
  local notification delivery, WatchConnectivity on paired hardware, widget on
  a real Home/Lock Screen, or field ground truth for bus ETAs/route geometry
  (simulator and unit/UI tests only; no device available in this environment).
- The GitHub Actions workflow was not executed remotely; only local XcodeGen,
  lint, unit/UI tests, app/widget/Watch simulator builds and Python data checks
  were run.
- Release archive, code signing, TestFlight/App Store submission and
  privacy-questionnaire submission were not attempted.
- `validate_transit_data.py --strict` is not green by design: 38 documented
  advisory warnings (29 `sparse_shape_segment`, 9 `variant_stop_off_corridor`)
  remain and are recorded in `docs/DATA-QUALITY.md`.
