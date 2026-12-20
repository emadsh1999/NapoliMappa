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
- **Commit:** `930a4b4` (Round 10: extend RealtimeCoordinator with vehicle matching and refresh loop).

## Repository tidy-up

_(filled in after code extractions)_

## Needs a decision

_(filled in at the end)_

## Not verified

- Physical device: no real Lock Screen/Dynamic Island, GPS, notification
  delivery or field ground truth (simulator and unit/UI tests only).
