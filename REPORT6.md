# Round 6 — Apple Maps-style card, Liquid Glass and map polish

Branch: `opencode-round6`, based on `opencode-round5` (`e338156`).
`main` stays untouched at `bbcb713`.

One commit per step, each with a build, the full test suite and zero new
compiler warnings:

| Step | Commit | Title | Tests after step |
| --- | --- | --- | --- |
| 1 | `613e60a` | Make saved place names optional and confirm deletes | 128 XCTest + 3 Swift Testing + 1 UI |
| 2 | `a0f3027` | Add 72-hour recent searches with dedupe and clear | 134 + 3 + 1 |
| 3 | `1cd2eb7` | Replace search and directions sheets with one map card | 134 + 3 + 1 |
| 4 | `08b602a` | Add 2D/3D map controls, layers and compass | 134 + 7 + 1 |
| 5 | `ba8e1de` | Show rail stations, bus-line stops and transfer labels on the map | 134 + 19 + 1 |
| 6 | `e9b03f6` | Adopt Liquid Glass for floating map controls with material fallback | 134 + 19 + 1 |
| 7 | `0d35c07` | Extract search, saved-place and map-control view models | 134 + 26 + 2 |
| 8 | this commit | Update README, architecture, screenshots and this report | 134 + 26 + 2 |

## Checklist (8 items)

| # | Requirement | Status | Evidence |
| --- | --- | --- | --- |
| 1 | Optional saved-place naming sheet (chips, Save/Skip, empty fallback, trim, limit, renameable); confirm every delete (batch once); App Group, deep links, widgets and Watch kept; tests | Done | `613e60a`; `SavedPlaceNaming`, `SavedPlacesController`, `SavedPlacesTests`; naming/delete shots in `docs/`; UI test saves with Skip and confirms a delete |
| 2 | `RecentSearch` + `RecentSearchesStore` outside App Group, max 30, dedupe, 72 h purge at launch/read/foreground, injectable clock; Recent UI with relative age, swipe delete, Clear confirmation; Settings note; Delete my history; tests | Done | `a0f3027`; `RecentSearch.swift`, `RecentSearchesStore.swift`, `RecentSearchesTests` (6 tests incl. 72 h boundary, dedupe, cap, delete/clear, persistence, Delete my history); `docs/shot-r6-step7-italian-search.png` |
| 3 | One search card over the map (small/medium/large detents, background interaction, drag indicator, corner radius, non-dismissable), idle chips + Add + Saved list with Edit + Recent, typing expands, place/directions in the same sheet; remove dead sheets; iPad/landscape side panel; VoiceOver order, 44 pt, Dynamic Type, Reduce Motion | Done | `1cd2eb7`; `MapCardView.swift`, `MapScreen.swift`, `OffersView.swift`; `DestinationSearchView.swift` and `TripPlannerView.swift` deleted, `LinePickerView` kept; step 3 shots + `shot-r6-step3-idle-saved-*`; UI test checks a single search field |
| 4 | Top-right glass controls: real 2D/3D toggle (~60° pitch), style/layers, recenter, tracking; rotate/tilt enabled; custom adaptive compass, built-in hidden, tap resets north; remember 2D/3D; preserve recenter/focus token/journey fitting/trip-follow; explain bridge; camera helper tests | Done | `08b602a`; `MapCameraHelper.swift`, `MapCameraTests` (4 tests), `StorageKey.mapIs3D/mapStyle`; 2D/3D dark/large-text shots; bridge explanation in `docs/ARCHITECTURE.md` and below |
| 5 | Station circles (white fill, coloured/segmented/neutral ring, key-station icons, clustering, priority, labels), all rail-like stations + faint rail lines, bus stops only for a chosen bus line with boarding/alighting large, segment medium, outside faded; journey leg colours + transfer walk labels; visible-region diffing, no rebuild on 15 s poll; signpost; pure stop-selection tests | Done | `ba8e1de`; `StationLayout.swift`, `StopPlan.swift`, `StationAnnotation.swift`, `StationAnnotationView.swift`, `TransitMapView.swift`; `StationLayoutTests` (12 tests); step 5 light/dark/large-text/clusters shots |
| 6 | Liquid Glass on custom floating elements only (`glassEffect`, `GlassEffectContainer`, `.glass`/`.glassProminent`), no glass-on-glass, grouped controls, `glassEffectID` morphing, Reduce Transparency/Increase Contrast, one `GlassBackground` with `#available(iOS 26, *)` + material fallback, remove conflicting backgrounds, previews for all paths | Done | `e9b03f6`; `Sources/App/GlassBackground.swift`; 8 screenshots incl. reduced-transparency, fallback, increase-contrast, large-text, iPad; 5 `#Preview` blocks |
| 7 | Extract search/saved/recents/map-controls state into `SearchViewModel`, `SavedPlacesViewModel`, `MapControlsModel` injected via environment; report new `AppModel` line count; no new `@unchecked Sendable`; localise new strings EN + IT with format styles; Swift Testing for new logic + XCTest where used; UI test for single card, save with Skip, delete confirmation | Done | `0d35c07`; 3 new view-model files; `MapScreen` injects them via `.environment`; **`AppModel.swift` is 2,448 lines (from 2,450; −2)**; `@unchecked Sendable` count unchanged at 7; 171-key catalog, 0 missing keys; 5 view-model tests + 2 Italian tests; 2 UI tests; Italian shots |
| 8 | Update README, `docs/ARCHITECTURE.md`, screenshots; run full tests plus app/widget/Watch builds; `REPORT6.md` checklist and pasted command results | Done | This report; final verification below (lint 0, 134 XCTest, 26 Swift Testing, 2 XCUITests, app/widget/watch builds succeeded, 0 compiler warnings) |

## Step details

### Step 1 — Optional saved-place names and confirmation before deleting

- `SavedPlaceNaming.swift` adds `SavedPlaceName` (max 40 characters, trimmed,
  Home / Work / Uni chips, fallback to the place name, address, or "Saved
  place") and `SavedPlaceRemoval` (unique valid ids; title "Remove X from saved
  places?" or "Remove N places?").
- `SavedPlacesController.swift` wraps `SavedPlacesStore` and owns the naming
  and pending-removal flow. `SavedPlacesStore.add` accepts `enteredName`,
  `rename` reuses the same trimmed/limited resolver; the stored JSON shape and
  App Group key are unchanged, so existing saved places decode without a custom
  name field (covered by a migration test).
- The bookmark action on search results, place cards, map context menus and
  saved-place rows asks for a name in a 320 pt sheet (chips, **Skip**, **Save**,
  blank keeps the default). Deleting one place or a batch (`Edit` selection)
  queues `SavedPlaceRemoval` and shows one confirmation alert; nothing is
  removed until **Remove** is tapped. **Undo was judged not cheap** (App Group
  sync + watch/widget refresh + no undo storage) and is deliberately not
  implemented; the confirmation is the safeguard, as allowed by the brief.
- App Group storage, deep links (`howtogo://route?saved=<id>`), widgets and the
  watch payload are unchanged and their existing tests stay green.
- Tests added: `SavedPlacesTests` — save with name/skip/empty fallback, legacy
  JSON decode, delete waits for confirmation, skip naming keeps default name
  (124 → 128 XCTest).
- Evidence: `docs/shot-r6-step1-naming-light.png`,
  `shot-r6-step1-naming-dark.png`, `shot-r6-step1-naming-large-text.png`,
  `shot-r6-step1-delete-confirm-light.png`, `shot-r6-step1-delete-confirm-dark.png`;
  UI test `testSaveWithSkipThenDeleteConfirmation`.

### Step 2 — 72-hour recent searches

- `RecentSearch` (Codable, stop id + coordinate identity) and
  `RecentSearchesStore` (`@MainActor @Observable`, injectable `UserDefaults`
  and `now`). It lives in `UserDefaults.standard` — outside the App Group so
  widgets and the watch never read it — caps at 30 newest entries, dedupes by
  stop id/coordinate updating `searchedAt`, and purges entries **strictly older**
  than 72 hours (exactly 72 h is kept) at init, on read, and on foreground
  refresh. `clear()` removes the stored key.
- The search UI gained a **Recent** section below saved places with relative
  age (`Text(date, style: .relative)`), swipe-to-delete, and **Clear** with a
  confirmation dialog. Settings explains the retention (72 h, max 30, outside
  widget/watch, removed by Delete my history) and `deletePersonalisationHistory`
  clears recents as well as the decision log and travel history.
- Tests added in `RecentSearchesTests` (6): 72 h boundary, dedupe/move to front,
  cap at 30, delete/clear persistence, Codable/stop identity round trip, and
  Delete my history also clears recents (128 → 134 XCTest). `StorageKey` test
  covers `recentSearches`.
- Evidence: `docs/shot-r6-step7-italian-search.png` (Recent section with
  relative ages in Italian) and `docs/shot-r6-step3-idle-saved-*.png` (Recent
  section under the Saved list).

### Step 3 — One search card over the map

- Deleted the dead `DestinationSearchView.swift` and `TripPlannerView.swift`;
  `LinePickerView` stays (still used by `AppModel.isShowingPicker`). The
  `OffersView.swift` component was split out for the offers debug path.
- `MapCardView` is now the single card for idle/search/results/place/destination/
  journey/tracking, presented as a bottom sheet in compact width with detents
  `[.height(150), .medium, .large]`, `presentationBackgroundInteraction(.enabled(upThrough: .medium))`,
  visible drag indicator, 24 pt corner radius and `interactiveDismissDisabled()`.
  Idle shows saved-place round chips, the **Add** chip, the Saved list with
  **Edit**, and Recent. Typing expands to `.large`; choosing a result shows the
  place card with **Directions**, and directions/trip UI stays in the same
  sheet. On regular width or compact height (iPad/landscape) the same content
  is a trailing side panel beside the map.
- The old duplicate top search control is gone; the map screen has one search
  field (UI test asserts exactly one). Map content has
  `accessibilitySortPriority(1)` and the card `0` so VoiceOver reads the map
  first. Controls keep 44 pt minimum targets; `@Environment(\.accessibilityReduceMotion)`
  skips animations when reduced motion is on; Dynamic Type is supported with
  scrollable card content.
- Evidence: `docs/shot-r6-step3-light.png`, `shot-r6-step3-dark.png`,
  `shot-r6-step3-large-text.png`, `shot-r6-step3-directions.png`,
  `shot-r6-step3-ipad.png`; Step 8 added
  `docs/shot-r6-step3-idle-saved-light.png`, `-dark.png`, `-large-text.png`
  showing the saved chip, Saved list (Edit) and Recent with real data.

### Step 4 — 2D/3D controls, layers and compass

- `MapCameraHelper.swift` holds the testable camera/configuration policy:
  `threeDPitch = 60`, `.realistic` for 3D and `.flat` for 2D, toggle keeps
  centre/distance/heading and changes only pitch, `centeredCamera` and layer
  configurations (Standard/Hybrid/Imagery). `MapLayerOption` provides
  Standard/Hybrid/Satellite with localised titles and symbols.
- `TransitMapView` enables rotate and tilt gestures, applies the selected
  configuration and elevation, hides the built-in compass and adds an adaptive
  custom `MKCompassButton` that resets north when tapped. Recenter,
  `mapFocusToken`, journey fitting and trip-follow behaviour are preserved by
  keeping their existing camera paths and applying the 2D/3D pitch through the
  helper.
- 2D/3D and style are persisted under `StorageKey.mapIs3D` / `StorageKey.mapStyle`
  (initially `@AppStorage` in `MapScreen`, moved to `MapControlsModel` in Step 7
  with the same keys, so the stored values migrate for free).
- **Bridge choice:** the app keeps the `MKMapView` bridge (`TransitMapView`)
  rather than SwiftUI `Map` because the map needs a custom cased polyline
  renderer, custom annotation views with clustering, visible-region stop
  diffing, and direct `MKMapCamera` pitch/heading control for the 2D/3D toggle
  and journey fitting. `MapCameraHelper` keeps the pure decisions testable
  without a live map view.
- Tests added: `MapCameraTests` — pitch/elevation, toggle preserves view,
  centered camera, layer configurations (3 → 7 Swift Testing).
- Evidence: `docs/shot-r6-step4-light-2d.png`, `shot-r6-step4-light-3d.png`,
  `shot-r6-step4-dark-3d.png`, `shot-r6-step4-large-text.png`.

### Step 5 — Station circles, bus-line stops and transfer labels

- `TransitStore.routeIndicesByStop` indexes routes per stop. `StationLayout.swift`
  contains the pure rail grouping (rail-like modes, 60 m tolerance), ring
  colours (single/segmented/neutral), key-station choice, and
  `StopSelectionPolicy.busStops`: all rail-like stops are always shown; bus and
  trolleybus stops appear only when such a line is chosen, and only that
  line's stops are selected with roles boarding/alighting > in-segment >
  outside (faded). Journey legs colour their stops like the leg and transfer
  walks get labels.
- `StopPlan.swift` (`MapStopPlan`, `StopPlanBuilder`) computes the plan from
  the immutable store and focused journey legs, **without** live timetable
  fields, and `TransitMapView` diffs by visible region and compares plans
  before touching annotations. A 15-second vehicle poll therefore does not
  rebuild stop annotations. `StationAnnotation` / `StationAnnotationView`
  draw white-filled circles with coloured/segmented/neutral rings, key-station
  mode icons, clustering (`clusteringIdentifier`, `displayPriority`), and
  labels only at zoom thresholds. Faint base rail lines are always overlaid.
  `AppLog.map` / `mapSignposter` add signposts for plan and annotation work.
- Tests added: `StationLayoutTests` (12) — rail-like modes always shown, bus
  line selection roles, outside-span stop faded, overlapping legs keep strongest
  role, station role/colour aggregation, 60 m grouping vs bus separation,
  bus-only feed cases, transfer walk label midpoint, stop plan ignoring live
  shifts, bundled rail stations and bundled bus line selection (7 → 19 Swift
  Testing).
- Evidence: `docs/shot-r6-step5-light.png`, `shot-r6-step5-dark.png`,
  `shot-r6-step5-large-text.png`, `shot-r6-step5-clusters.png`.

### Step 6 — Liquid Glass with a material fallback

- `Sources/App/GlassBackground.swift` is the single entry point for custom
  floating surfaces:
  - `GlassBackground` ViewModifier + `.glassBackground(_:kind:interactive:)`:
    Reduce Transparency → opaque `systemBackground` + outline; iOS 26+ →
    `glassEffect(glass, in: shape)` (outline only when Increase Contrast);
    otherwise → `.ultraThinMaterial` + outline + shadow. Increase Contrast
    thickens outlines on every path.
  - `GlassGroup` wraps `GlassEffectContainer(spacing:content:)` on iOS 26+ and
    is a passthrough before; `glassSurfaceID` wraps `glassEffectID(_:in:)` for
    in-place morphing; `glassCircleButtonStyle` wraps `.glass` +
    `.buttonBorderShape(.circle)`; `glassProminentButtonStyle` wraps
    `.glassProminent`; `GlassButtonMetrics` keeps 44 pt targets on iOS 26.
- `MapScreen` groups the header, freshness and location banners in `GlassGroup`
  with surface IDs; the header controls and banners use the glass background.
  `MapCardView` uses `.glass` for the round bookmark/close/track buttons and
  `.glassProminent` for **Directions** / journey actions, with glass disabled
  on the iPad side sheet (which is itself glass) so glass is never layered on
  glass. Native sheets and toolbars keep system chrome.
- Preview environment hooks `glassFallbackForced` and
  `glassReduceTransparencyForced` plus debug launch flags
  `DEMO_REDUCE_TRANSPARENCY=1` and `DEMO_GLASS_FALLBACK=1` allow both paths to
  be inspected in previews/simulator. Five `#Preview` blocks cover light, dark,
  large Dynamic Type, Reduce Transparency and the iOS 17 material fallback.
- Tests: existing suite (no new test type added in this step; view models and
  localisation tests followed in Step 7).
- Evidence: `docs/shot-r6-step6-light.png`, `-dark.png`, `-large-text.png`,
  `-reduced-transparency.png`, `-fallback.png`, `-increase-contrast.png`,
  `-place.png`, `-ipad.png`.

### Step 7 — View-model extraction, localisation and tests

- New `@MainActor @Observable` view models (no `@unchecked Sendable` added;
  repository total stays 7):
  - `SearchViewModel` (`Sources/App/SearchViewModel.swift`): search-card open/
    close, query, in-flight resolution guard, suggestions through
    `PlaceSearchModel`, recent-search operations delegated to
    `RecentSearchesStore`.
  - `SavedPlacesViewModel` (`Sources/App/SavedPlacesViewModel.swift`): wraps
    `SavedPlacesController`; owns saved list, sheet visibility, pending name,
    pending removal, bookmark decision, rename/move; `onPlacesChanged` forwards
    to `AppModel` so watch/widget sync still runs.
  - `MapControlsModel` (`Sources/App/MapControlsModel.swift`): `is3D`, style,
    localised toggle labels, persistence under the existing storage keys.
- `AppModel` now creates/receives these three models (injectable in init, along
  with an injectable `RecentSearchesStore`) and `MapScreen` injects them via
  `.environment(...)`. `MapHeaderControls`, `MapCardView` and `SavedPlacesView`
  read them from the environment; `MapScreen` no longer has `@AppStorage` or
  the duplicate search/recents state. `AppModel` keeps orchestration
  forwarding (deep links, planner saved list, debug flags, widget/watch sync).
  **New `AppModel.swift` line count: 2,448** (base `e338156`: 2,450). The
  reduction is small because the remaining lines are orchestration/forwarding,
  not view state; this is reported as-is rather than inflated.
- Localisation: `Resources/Localizable.xcstrings` now has **171 keys**; all
  Round 6 strings (search card, naming, delete confirmation, recents, map
  controls/layers, station labels, glass accessibility labels, Settings notes)
  are translated to Italian. Programmatic strings use `String(localized:)`
  with positional format specifiers in Italian (for example
  `"Remove %@ from saved places?"` → `"Rimuovere %@ dai luoghi salvati?"`,
  `"Remove %lld places?"` → `"Rimuovere %lld luoghi?"`,
  `"Walk %lld min"` → `"%lld min a piedi"`). Recent stop rows render the
  "Transit stop" subtitle in the current locale at display time so an entry
  saved before a language switch follows the new language. A stringsdata audit
  of the built app found **0 extracted keys missing from the catalog and 0
  catalog keys without an Italian translation**.
- Tests added:
  - `Tests/ViewModelTests.swift` (5 Swift Testing): `SearchViewModel` query
    lifecycle + resume-safe recents (boundary/dedupe/delete/clear), 2D/3D +
    style persistence and invalid style fallback, saved-place skip/name/
    confirmed single and batch removal, rename and move.
  - `Tests/LocalizationTests.swift` (2 Swift Testing): compiled Italian bundle
    contains the new Round 6 strings; removal titles format correctly in
    Italian.
  - `Tests/RecentSearchesTests.swift`: updated for `model.searchModel`.
  - `UITests/MapSmokeUITests.swift`: kept the single-search-field launch test
    and added `testSaveWithSkipThenDeleteConfirmation` — launches with
    `SKIP_LOCATION=1` and `DEMO_RESET_SAVED_PLACES=1`, searches "Dante", taps
    the "Save DANTE …" suggestion, taps **Skip**, taps **Remove saved place**,
    asserts the "…from saved places?" dialog, taps **Remove**, and asserts the
    bookmark returns to **Save place**. (The brief asked for the delete
    confirmation to be seen; the test confirms it and finishes the deletion.)
  - Totals after Step 7: **134 XCTest + 26 Swift Testing in 6 suites + 2
    XCUITests**.
- Evidence: `docs/shot-r6-step7-light.png`,
  `shot-r6-step7-italian.png`, `shot-r6-step7-italian-dark.png`,
  `shot-r6-step7-italian-large-text.png`, `shot-r6-step7-italian-search.png`
  (Italian place card with "Indicazioni" and search/recents with "Recenti",
  "Aggiungi", "Cancella", "Fermata del trasporto pubblico").
- Notes: the app catalog already had 21 keys before this round; the
  translations for the new keys and some existing untranslated system strings
  were added. Italian wording was authored in this round and checked in the
  simulator and compiled-bundle tests, not by a native-speaker reviewer.

### Step 8 — Documentation, screenshots and final verification

- Updated `README.md`: Round 6 feature descriptions, new screenshots,
  debug flags (`DEMO_RESET_SAVED_PLACES`, `DEMO_REDUCE_TRANSPARENCY`,
  `DEMO_GLASS_FALLBACK`, updated `DEMO_SEARCH`/`DEMO_PLANNER`/`DEMO_QUERY`),
  localisation section, project layout and roadmap.
- Updated `docs/ARCHITECTURE.md`: dependency diagram with the three view
  models, environment injection and ownership table, search card/saved/recents
  design, map controls/stations/Liquid Glass sections, updated persistence
  table, localisation, concurrency audit (7 `@unchecked Sendable`), test counts.
- Added Step 8 screenshots from the actual UI (captured with a temporary
  XCUITest harness, exported from the xcresult, harness removed before the
  final test run): `docs/shot-r6-step1-naming-light.png`, `-dark.png`,
  `-large-text.png`, `shot-r6-step1-delete-confirm-light.png`, `-dark.png`,
  `shot-r6-step3-idle-saved-light.png`, `-dark.png`, `-large-text.png`.
- Ran the final verification below.

## Verified

- `xcodegen generate` exits 0 with the committed sources.
- `./scripts/lint.sh` exits 0 (SwiftLint, no violations).
- Full `xcodebuild test` on iPhone 18 Pro simulator
  `D2500FA1-EF95-4868-9585-82FC12DAC0E3` (iOS 27.0): **TEST SUCCEEDED** —
  134 XCTest 0 failures, 26 Swift Testing in 6 suites passed, 2 XCUITests
  0 failures; 0 Swift compiler warnings (only the usual
  `appintentsmetadataprocessor` tool notices).
- `HowToGoWidgets` scheme builds for the iPhone simulator: **BUILD SUCCEEDED**,
  0 compiler warnings.
- `HowToGoWatch` scheme builds for the watch simulator
  `3662207C-D05E-4615-85F8-9505F99075F0`: **BUILD SUCCEEDED**, 0 compiler
  warnings.
- Localisation audit of built `.stringsdata` vs `Resources/Localizable.xcstrings`:
  166 extracted keys, 171 catalog keys, 0 missing, 0 without Italian.
- Simulator visual checks (iPhone 18 Pro, except the iPad shot on iPad Pro
  13-inch `E20E2B70-DAC2-466D-B8C5-B76741974152`):
  - Step 1: naming sheet with chips and Save/Skip, saved place card, delete
    confirmation — light, dark, large Dynamic Type.
  - Step 2/3: single search card with Recent section, saved chip + Saved list
    with Edit and Recent — light, dark, large Dynamic Type, iPad; search
    results and directions inside the same sheet.
  - Step 4: 2D flat vs 3D pitched map, map layer menu; light, dark, large text.
  - Step 5: station circles, segmented rings, bus-line stops, clusters; light,
    dark, large text.
  - Step 6: glass header, banners, place-card buttons and side sheet; light,
    dark, large text, iPad, reduced-transparency path, forced material
    fallback, Increase Contrast (via `xcrun simctl ui … increase_contrast`).
  - Step 7: Italian place card and search/recents; light, dark, large text.

## Not verified / known gaps

1. **Undo after deleting a saved place was not implemented** — judged not
   cheap because of App Group + widget + watch synchronization and the lack of
   an undo store. The brief allows skipping it; deletion always asks first.
2. **Real system Reduce Transparency was not toggled in the simulator.**
   `xcrun simctl ui` has no Reduce Transparency switch, so the path was
   verified with the preview environment key and `DEMO_REDUCE_TRANSPARENCY=1`
   on the iOS 27 simulator; the SwiftUI `accessibilityReduceTransparency`
   read is the same code path. Reduce Motion is handled in code
   (`accessibilityReduceMotion`) but has no separate screenshot because a
   static screenshot cannot show the difference.
3. **Pre-iOS-26 Liquid Glass fallback was forced on the iOS 27 simulator**
   with `DEMO_GLASS_FALLBACK=1` (and the preview hook), not run on an actual
   iOS 17–25 runtime. The `.ultraThinMaterial` API itself is iOS 15+.
4. **Saved-list Edit mode / swipe-to-delete and reorder gestures were not
   screenshot-verified**; the controller logic is unit-tested and the delete
   confirmation is verified from the place card and via the UI test. The idle
   card with real saved-place data was captured in Step 8
   (`shot-r6-step3-idle-saved-*`), filling the Step 3 gap.
5. **Large Dynamic Type truncates the round saved-place chip label** (e.g.
   "DAN…" for "DANTE - M1") at accessibility sizes; VoiceOver reads the full
   name and the Saved list row shows the full name. Observed in
   `shot-r6-step3-idle-saved-large-text.png`.
6. **Map gestures and compass tap were not automated in a UI test.** The
   camera helper logic is unit-tested (4 Swift Testing tests) and the 2D/3D
   visual difference is screenshotted; interactive rotate/tilt, compass reset,
   journey fitting and trip-following were kept intact but not re-driven by an
   end-to-end test this round.
7. **Italian translations were not reviewed by a native speaker.** Runtime
   Italian was screenshotted for the place card and search/recents; other
   strings are checked in the compiled `it.lproj` bundle tests.
8. **The three view-model tests are not exhaustive UI tests** for every
   gesture; they cover state transitions, persistence and formatting. The
   device/simulator validation is on iPhone 18 Pro / iPad Pro simulators only,
   not physical hardware, and Watch/widget builds were compiled, not launched
   on a watch or home screen in Step 8.
9. **`AppModel` only dropped from 2,450 to 2,448 lines.** The extracted view
   models own the search/saved/map-control state and UI sees them via the
   environment, but `AppModel` still orchestrates directions, deep links,
   watch/widget sync and planners. Further splitting needs characterization
   tests and is left for a future round.

## Final verification (pasted)

```
$ DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodegen generate
GEN=0

$ ./scripts/lint.sh
LINT=0

$ DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
    -project HowToGo.xcodeproj -scheme HowToGo \
    -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
TEST_EXIT=0
COMPILER_WARNINGS=0
...
	 Executed 134 tests, with 0 failures (0 unexpected) in 6.419 (6.465) seconds
	 Executed 134 tests, with 0 failures (0 unexpected) in 6.419 (6.466) seconds
✔ Test run with 26 tests in 6 suites passed after 1.167 seconds.
Test Case '-[HowToGoUITests.MapSmokeUITests testLaunchShowsTheMapAndSingleSearchCard]' passed (9.017 seconds).
Test Case '-[HowToGoUITests.MapSmokeUITests testSaveWithSkipThenDeleteConfirmation]' passed (20.746 seconds).
	 Executed 2 tests, with 0 failures (0 unexpected) in 29.763 (29.772) seconds
** TEST SUCCEEDED **

$ DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
    -project HowToGo.xcodeproj -scheme HowToGoWidgets \
    -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' \
    -derivedDataPath build-widget CODE_SIGNING_ALLOWED=NO build
WIDGET_EXIT=0
COMPILER_WARNINGS=0
** BUILD SUCCEEDED **

$ DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
    -project HowToGo.xcodeproj -scheme HowToGoWatch \
    -destination 'platform=watchOS Simulator,id=3662207C-D05E-4615-85F8-9505F99075F0' \
    -derivedDataPath build-watch CODE_SIGNING_ALLOWED=NO build
WATCH_EXIT=0
COMPILER_WARNINGS=0
** BUILD SUCCEEDED **

# Localisation audit of built stringsdata against the catalog
extracted 166 catalog 171 missing 0 without_it 0
```

The only Xcode warnings are `appintentsmetadataprocessor` notices
("Metadata extraction skipped, no AppIntents.framework dependency found"),
emitted because the app/widget do not link AppIntents; they are not source
warnings and were present before this round.

## Final size

- Sources: 66 Swift files; production + tests + UI tests: 21,836 lines
  (including the new test files); `Sources/Features/AppModel.swift`: 2,448
  lines (was 2,450); `Sources/App/MapScreen.swift`: 313 lines (was 783).
- `Resources/Localizable.xcstrings`: 171 keys with English source + Italian
  translations.
- `@unchecked Sendable` in `Sources`: 7 (unchanged; no new ones).

## Push

Only `opencode-round6` is pushed; `main` remains at `bbcb713` and is never
touched by this round.
