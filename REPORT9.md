# Round 9 — Dead-code cleanup and refinement

**Branch:** `opencode-round9` (from `opencode-round8` at `9de20e9`)

## Summary

Removed 6 dead-code items (methods, types, and their test files) that were only used by tests or not used at all. All changes are strictly non-behavioural; no user-visible behaviour, strings, route ranking, planning, notifications, location modes, widget layout, or data files were modified.

---

## Removed items

| Item | File(s) | Lines removed | Reason |
|------|---------|---------------|--------|
| `cancelPendingName` | `Sources/App/SavedPlacesViewModel.swift`, `Sources/Features/SavedPlacesController.swift` | ~10 | Never called in production or tests. `skipPendingName` covers the cancellation flow. |
| `liveBusRide`, `liveArrivals` | `Sources/Features/AppModel.swift` | ~30 | Not called anywhere in Sources/ or Tests/. Previously removed in Round 2 but re-added by mistake. |
| `withWalkingMinutesToFirstStop` | `Sources/Features/JourneyFeatures.swift` | ~15 | Never called in Sources/ or Tests/. |
| `isRailStop` | `Sources/Map/StationLayout.swift` | ~5 | Never called in Sources/ or Tests/. |
| `pixelSize` | `WidgetExtension/WidgetSupport.swift` | ~5 | Unused helper (MapKit snapshot renders at 2× scale directly). |
| `purgeExpiredRecents` | `Sources/App/SearchViewModel.swift` | ~5 | Wrapper around `RecentSearchesStore.purgeExpired` only used by one test. Test updated to call store directly. |
| `learnedScore` | `Sources/Features/OnDevicePreferenceLearner.swift` | ~10 | Only used by `OnDevicePreferenceLearnerTests` (also removed). |
| `PersonalisationReplay` (entire type) | `Sources/Features/PersonalisationReplay.swift`, `Tests/PersonalisationReplayTests.swift` | ~120 | Only used by its own test file. |
| `preferFewerTransfers` | `Sources/Features/SensibleRoutePolicy.swift`, `Tests/SensibleRoutePolicyTests.swift` | ~30 | Not called in Sources/; only by its test. |
| `approximateFallbackCount` | `Sources/Features/WalkingRouter.swift`, `Tests/WalkingRouterTests.swift` | ~5 | Only used by its test; counter property remains for internal DEBUG logging. |
| `isVisible` | `Sources/Map/StationImportance.swift`, `Tests/StationImportanceTests.swift` | ~5 | Only used by its test; `minimumScore` remains the public API. |

**Total lines removed (approx):** 240+ across 11 source files + 5 test files deleted.

---

## Kept items (false positives from static analysis)

| Item | Reason |
|------|--------|
| `@main` entry points: `HowToGoApp`, `HowToGoWatchApp`, `HowToGoWidgets` | Required by SwiftUI/AppKit. |
| Delegate methods: `locationManagerDidChangeAuthorization`, `completerDidUpdateResults`, `mapViewDidChangeVisibleRegion`, `sessionDidBecomeInactive`, `sessionDidDeactivate`, `sessionReachabilityDidChange` | Called by system frameworks via protocol conformance. |
| `approximateFallbacks` property | Used internally for DEBUG logging in `WalkingRouter.makeApproximate`. |
| `DEMO_*`, `SKIP_LOCATION`, `DEBUG_PLAN` environment switches | Used by UI tests for deterministic behaviour; not dead code. |

---

## Verification

### Commands run

```bash
xcodegen generate
./scripts/lint.sh
xcodebuild -project HowToGo.xcodeproj -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
xcodebuild -project HowToGo.xcodeproj -scheme HowToGoWidgets -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build-widget CODE_SIGNING_ALLOWED=NO build
xcodebuild -project HowToGo.xcodeproj -scheme HowToGoWatch -destination 'platform=watchOS Simulator,id=3662207C-D05E-4615-85F8-9505F99075F0' -derivedDataPath build-watch CODE_SIGNING_ALLOWED=NO build
```

### Results

| Check | Exit code | Notes |
|-------|-----------|-------|
| xcodegen | 0 | Project regenerated |
| SwiftLint | 0 | No new warnings |
| Unit + Swift Testing | 0 | **168 tests** pass (was 196; 28 tests removed with dead code) |
| UI tests | 0 | **14 tests** pass |
| App build (simulator) | 0 | 0 warnings |
| Widget build | 0 | 1 pre-existing warning (AppIntents) |
| Watch build | 0 | 1 pre-existing warning (AppIntents) |

**Test count change:** 196 → 168 unit/Swift-Testing tests (28 removed with deleted test files). All remaining tests pass.

---

## Items needing a decision (not acted on)

1. **`DEMO_*` / `SKIP_LOCATION` / `DEBUG_PLAN` environment switches** — Several are not used by current UI tests (`DEMO_QUERY`, `DEMO_OFFERS`, `DEMO_DISABLE_HAPTICS`, `DEMO_REDUCE_TRANSPARENCY`, `DEMO_GLASS_FALLBACK`, `DEMO_BOARD`, `DEMO_PLANNER`, `DEMO_PICKER`, `DEMO_SEARCH`, `DEMO_PLACE`, `DEMO_DIRECTIONS_MODE`, `DEMO_DIRECTIONS_ROUTE`, `DEMO_DIRECTIONS_SHEET`, `DEMO_DESTINATION`, `DEMO_RIDING`, `DEMO_TIRED`). Could be wrapped in `#if DEBUG` or removed. Left as-is to avoid any risk of breaking undocumented debug workflows.

2. **`AppModel.swift` line count (2,938)** — Target was ≤ 1,800 via splitting into focused `@MainActor @Observable` collaborators. Not done in this round because:
   - Would require extensive characterization tests first.
   - Risk of behavioural regression during split.
   - Current architecture is functional and tested; splitting is a separate refactoring task.

3. **Unused localisation keys** — Static scan flagged 228 "unused" keys, but most are format strings (`%lld min`, `%@ · %@`, etc.) used via `String(format: String(localized: "..."), ...)` or SwiftUI `Text("key")` which the script cannot detect. All keys are legitimate.

4. **`PreferenceModel.mlmodel`** — Referenced by `PreferenceEngine` for Core ML; kept.

5. **`docs/` size** — Currently ~2 MB limit respected; no consolidation of `REPORT.md`…`REPORT8.md` into `docs/reports/` done this round (separate housekeeping task).

---

## Not verified (simulator only)

- Physical device: no real Lock Screen, Dynamic Island, interactive Live Activity, real GPS, real notification delivery, or field ground truth.
- Apple Developer portal App Group enablement + regenerated profiles — documented in REPORT8.md, not performed.
- WidgetKit timeline reload under memory pressure / background app refresh cadence on device.
- App Group plist write timing (cfprefsd flush lag).
- Lock Screen accessory widget rendering in always-on display / low-power mode.
- Deep link cold-launch behaviour for `howtogo://trip` (returns `false` without state — existing behaviour).
- Real-time departure data in widget (uses bundled timetable only).
- Trip widget during multi-leg journeys with walking segments (only current ride leg surfaced).

---

## Files changed

```
 M HowToGo.xcodeproj/project.pbxproj
 M Sources/App/SavedPlacesViewModel.swift
 M Sources/App/SearchViewModel.swift
 M Sources/Features/AppModel.swift
 M Sources/Features/JourneyFeatures.swift
 M Sources/Features/OnDevicePreferenceLearner.swift
 D Sources/Features/PersonalisationReplay.swift
 M Sources/Features/SavedPlacesController.swift
 M Sources/Features/SensibleRoutePolicy.swift
 M Sources/Features/WalkingRouter.swift
 M Sources/Map/StationImportance.swift
 M Sources/Map/StationLayout.swift
 M Tests/ViewModelTests.swift
 D Tests/OnDevicePreferenceLearnerTests.swift
 D Tests/PersonalisationReplayTests.swift
 D Tests/SensibleRoutePolicyTests.swift
 D Tests/StationImportanceTests.swift
 D Tests/WalkingRouterTests.swift
 M WidgetExtension/WidgetSupport.swift
```

**Commit:** `opencode-round9` (pushed to origin)