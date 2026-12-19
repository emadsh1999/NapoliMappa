# Round 9 — Dead-code cleanup and refinement

**Branch:** `opencode-round9` (from `opencode-round8` at `9de20e9`)

## Summary

Removed dead code that had no production callers and removed only the individual
tests that directly called the removed test-only helpers. Four test files that
were initially deleted wholesale were restored from `opencode-round8` and trimmed
to keep all unrelated coverage. No user-visible behaviour, visible strings, route
ranking, planning, notification timing, location modes, widget layout, or data
files were changed.

Also fixed the privacy document's widget network wording and made the BusOne
client identifier read the real app version from `Info.plist`.

---

## Removed items

| Item | File(s) | Source lines removed | Reason / test handling |
|------|---------|----------------------|------------------------|
| `cancelPendingName` | `Sources/App/SavedPlacesViewModel.swift`, `Sources/Features/SavedPlacesController.swift` | 8 | Never called in production or tests; `skipPendingName` covers the cancellation flow. |
| `liveBusRide`, `liveArrivals` | `Sources/Features/AppModel.swift` | 26 | No callers in `Sources/` or `Tests/` (duplicate removal from Round 2). |
| `withWalkingMinutesToFirstStop` | `Sources/Features/JourneyFeatures.swift` | 14 | No callers. |
| `isRailStop` | `Sources/Map/StationLayout.swift` | 4 | No callers. |
| `pixelSize(for:)` | `WidgetExtension/WidgetSupport.swift` | 4 | Unused helper. |
| `purgeExpiredRecents` | `Sources/App/SearchViewModel.swift` | 4 | Test-only wrapper; `Tests/ViewModelTests.swift` now calls `recents.purgeExpired(at:)` directly, so expiry coverage is retained. |
| `learnedScore(vector:)` | `Sources/Features/OnDevicePreferenceLearner.swift` | 9 | Test-only getter; removed the 2 tests that called it (`testMorningMetroEveningBusUserIsLearnedWithinFortyDecisions`, `testLearnedBlendIsBoundedAndNeverExceedsMaximumWeight`). The other 3 tests in `OnDevicePreferenceLearnerTests.swift` remain. |
| `PersonalisationReplay` (entire type) | `Sources/Features/PersonalisationReplay.swift`, `Tests/PersonalisationReplayTests.swift` | 104 source + 166 test | Only exercised by its own test file; deleted the type and its 2 replay tests. |
| `preferFewerTransfers` | `Sources/Features/SensibleRoutePolicy.swift` | 24 | Only called by `testFewerTransfersWinsWithinFiveMinutes`, which was removed; the other 6 tests in `SensibleRoutePolicyTests.swift` remain. |
| `approximateFallbackCount()` | `Sources/Features/WalkingRouter.swift` | 5 | Test-only getter; removed `testFailedMapKitLookupRetriesOnceThenReturnsTheApproximateFallback`, which called it. The other 13 tests in `WalkingRouterTests.swift` remain; the internal counter stays for DEBUG logging. |
| `isVisible(score:latitudinalDelta:)` | `Sources/Map/StationImportance.swift` | 4 | Test-only helper; removed only the 3 `#expect` assertions that called it from `zoomTableIsMonotonic`. All 7 Swift Testing tests and the `minimumScore` assertions in `StationImportanceTests.swift` remain. |

**Source lines removed:** 206 lines across 11 modified source files plus the
deleted `PersonalisationReplay.swift` (104 lines). Net branch diff against
`opencode-round8`: 174 insertions, 499 deletions (325 net lines removed),
including the new `REPORT9.md`, restored/trimmed tests, and the privacy/version
fixes.

### Restored test files and test-count accounting

These four files were restored from `opencode-round8` and only the listed tests or
assertions were removed:

| Test file | Tests in Round 8 | Tests now | What was removed |
|-----------|------------------|-----------|------------------|
| `Tests/WalkingRouterTests.swift` | 14 | 13 | 1 test calling `approximateFallbackCount` |
| `Tests/StationImportanceTests.swift` | 7 Swift Testing tests | 7 Swift Testing tests | 3 assertions calling `isVisible` inside a retained test |
| `Tests/SensibleRoutePolicyTests.swift` | 7 | 6 | 1 test calling `preferFewerTransfers` |
| `Tests/OnDevicePreferenceLearnerTests.swift` | 5 | 3 | 2 tests calling `learnedScore` |

**Final test totals:** 190 XCTest + 68 Swift Testing + 14 UI tests (all passing).
Round 8 had 196 XCTest + 68 Swift Testing + 14 UI tests. The 6 removed XCTest
tests are: 4 individual tests for removed test-only helpers plus 2
`PersonalisationReplayTests` removed with the dead `PersonalisationReplay` type.
No Swift Testing or UI tests were removed; their totals are unchanged.

---

## Kept items (false positives from static analysis)

| Item | Reason |
|------|--------|
| `@main` entry points: `HowToGoApp`, `HowToGoWatchApp`, `HowToGoWidgets` | Required by SwiftUI/AppKit. |
| Delegate methods: `locationManagerDidChangeAuthorization`, `completerDidUpdateResults`, `mapViewDidChangeVisibleRegion`, `sessionDidBecomeInactive`, `sessionDidDeactivate`, `sessionReachabilityDidChange` | Called by system frameworks via protocol conformance. |
| `approximateFallbacks` property | Used internally for DEBUG logging in `WalkingRouter`. |
| `DEMO_*`, `SKIP_LOCATION`, `DEBUG_PLAN` environment switches | Used by UI tests or debug workflows for deterministic behaviour; not dead code. |

---

## Privacy document and BusOne client version

- `docs/PRIVACY.md`: the widgets section now states that the saved-places widget
  uses `MKMapSnapshotter` to render a static map image, which loads map tiles
  from Apple as a system service; widgets still make no direct network requests
  and do not read live location. The "Nothing else" section was clarified so it
  does not contradict the Apple MapKit map-tile service.
- `docs/PRIVACY.md`: outgoing header examples now match the real app version
  `0.2.0` build `2`: `HowToGo/0.2.0 (2; personal iOS app; github.com/emadsh1999/NapoliMappa)`.
- `Sources/Data/Realtime/ANMRealtimeClient.swift`: `clientIdentifier` now reads
  `CFBundleShortVersionString` and `CFBundleVersion` from the main bundle's
  `Info.plist` (currently `0.2.0` and `2`) instead of the hard-coded `0.4`.
  BusOne attribution and repository path are preserved. This is an internal HTTP
  header change only; no visible UI strings changed.

---

## Verification

### Commands run

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project HowToGo.xcodeproj -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
./scripts/lint.sh
xcodebuild -project HowToGo.xcodeproj -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
xcodebuild -project HowToGo.xcodeproj -scheme HowToGoWidgets -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build-widget CODE_SIGNING_ALLOWED=NO build
xcodebuild -project HowToGo.xcodeproj -scheme HowToGoWatch -destination 'platform=watchOS Simulator,id=3662207C-D05E-4615-85F8-9505F99075F0' -derivedDataPath build-watch CODE_SIGNING_ALLOWED=NO build
```

### Results

| Check | Exit code | Output summary |
|-------|-----------|----------------|
| Unit + Swift Testing + UI tests | 0 | `Executed 190 tests, with 0 failures`; `✔ Test run with 68 tests in 12 suites passed`; `Executed 14 tests, with 0 failures`; `** TEST SUCCEEDED **` |
| SwiftLint | 0 | No output (clean) |
| App build (simulator) | 0 | `** BUILD SUCCEEDED **` — 0 warnings |
| Widget build | 0 | `** BUILD SUCCEEDED **` — 0 warnings |
| Watch build | 0 | `** BUILD SUCCEEDED **` — 0 warnings |

### Test output (key lines)

```text
Test Suite 'HowToGoTests.xctest' passed at 2026-12-19 23:19:09.369.
	 Executed 190 tests, with 0 failures (0 unexpected) in 7.301 (7.345) seconds
✔ Test run with 68 tests in 12 suites passed after 1.136 seconds.
Test Suite 'HowToGoUITests.xctest' passed at 2026-12-19 23:22:32.083.
	 Executed 14 tests, with 0 failures (0 unexpected) in 197.387 (197.401) seconds
** TEST SUCCEEDED **
```

### Build output (key lines)

```text
APP_BUILD_EXIT=0
** BUILD SUCCEEDED **
WIDGET_EXIT=0
** BUILD SUCCEEDED **
WATCH_EXIT=0
** BUILD SUCCEEDED **
LINT_EXIT=0
```

---

## Items needing a decision (not acted on)

1. **`DEMO_*` / `SKIP_LOCATION` / `DEBUG_PLAN` environment switches** — Several
   are not referenced by current UI tests, but are left as-is to avoid breaking
   deterministic debug workflows.
2. **`AppModel.swift` line count (2,938)** — The collaborator split target was
   not performed in this pass; it requires characterization tests and is a
   separate behaviour-preserving refactor.
3. **Unused localisation key scan** — A static scan flagged many keys as unused,
   but most are format strings or `Text("...")` keys used dynamically; no visible
   strings were removed.
4. **Report consolidation into `docs/reports/`** — Not part of this follow-up.

---

## Not verified (simulator only)

- Physical device: no real Lock Screen, Dynamic Island, interactive Live Activity,
  real GPS, real notification delivery, or field ground truth.
- Apple Developer portal App Group enablement and regenerated profiles.
- WidgetKit timeline reload under memory pressure / background app refresh cadence
  on a real device.
- BusOne server receipt of the dynamic version header from a signed App Store
  build (verified by code inspection and simulator build/test only).
