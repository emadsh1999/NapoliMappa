# Round 14 — Remove Settings/Privacy UI, fixed background behaviour, orientation fix (`opencode-round14`)

**Branch:** `opencode-round14` (from `opencode-refined` at `11a8369`). `main`
is untouched; no push to `main`.

Goal: make HowToGo a personal, non-commercial app that just works in the
background — no Settings or Privacy screens, reminders and on-device
personalisation always on, and a clean Release build without the orientation
warning.

## 1. Settings and Privacy screens removed

- Deleted `Sources/Features/SettingsView.swift` and
  `Sources/Features/PrivacyView.swift`.
- Removed the gear button (`Settings and personalisation`) from the floating
  map-control row in `Sources/App/MapScreen.swift`. The four remaining controls
  (Saved places, Map style, 2D/3D, Recenter) are equal 44 pt glass circles with
  10 pt spacing, trailing-aligned. No behaviour of those controls changed.
- Removed the Settings sheet presentation from `Sources/App/MapCardView.swift`.
- Removed the dead `isShowingSettings`, `openSettings()`,
  `setTripRemindersEnabled`, `setPersonalisationEnabled`,
  `resetPersonalisationLearning`, `tripRemindersEnabled`,
  `personalisationEnabled`, `personalisationDecisionCount`,
  `personalisationTrainingCount`, `isLearningPreferences` and the
  observation-revision plumbing.
- Removed 38 localisation keys used only by the deleted screens (privacy text,
  Settings section titles, reset/delete confirmation copy, “learning” copy).
  `swiftlint` and a repository grep confirm no `SettingsView`, `PrivacyView`,
  `isShowingSettings`, `openSettings`, `settings-privacy-link` or
  `privacy-screen` references remain in sources, tests or UI tests. Periphery
  was not installed in this environment, so dead-code confirmation was by
  grep plus the compiler (all targets, including tests, build with no unused
  symbol diagnostics) rather than a Periphery run.

## 2. Background behaviour is now fixed

### Trip reminders

- `TripCoordinator` no longer has a `remindersEnabled` flag, a `defaults`
  dependency, `setRemindersEnabled`, or any reading/writing of the old
  `trip_reminders_enabled_v1` key. A legacy stored `false` is ignored.
- Permission is requested only from the rider's explicit action:
  `startTrip()` and pressing “I'm waiting” (`toggleWaiting()` when entering the
  waiting state). Nothing prompts at launch, and there is no route to a
  permission prompt from any settings screen (none exists).
- If permission is denied, `requestAuthorizationIfNeeded()` returns false,
  `notificationsAuthorized` stays false, and every reconciliation attempt
  cancels/skips reminders silently. The system permission request itself is not
  shown again after a denial (iOS behaviour); the app has no custom nag UI.
- Reminders are still scheduled only while `isRiding` (a started/followed trip)
  and are cancelled on end/cancel. Round 7 scheduling fixes (fixed fire time,
  two-minute ETA shift threshold, time-sensitive only for “arriving”, stable
  per-leg identifiers, no delivered-banner removal) are unchanged.
- “I'm waiting” requests permission at that moment but does not schedule trip
  reminders until a trip is actually started.

### Personalisation

- `DecisionLog.isEnabled` is now a constant `true`; the old setter and the
  `personalisation_enabled_v1` key were removed and a legacy stored `false` is
  ignored without touching the stored decision log or learned weights.
- `PersonalisationService` no longer exposes settings toggles, UI state or a
  revision counter; it always logs picks and trains on-device as before.
- Removed the “learning” wording and thresholds that fed the Settings summary.
  The rule that personalisation only reorders the sensible set and never
  removes, hides or filters options is unchanged.
- `deletePersonalisationHistory()` and `DecisionLog.resetLearned(at:)` remain
  as internal/test/maintenance functions (storage and recents tests call them)
  but have no UI.

## 3. Privacy manifest

- `Resources/PrivacyInfo.xcprivacy` now declares both `CA92.1` and `1C8F.1`
  as required reasons for `NSPrivacyAccessedAPICategoryUserDefaults`. The same
  file is bundled in the app and widget extension targets via `project.yml`.
- `PrivacyManifestTests` now asserts the reason set is exactly
  `["CA92.1", "1C8F.1"]` and still checks no tracking / no collected data.
- `docs/PRIVACY.md` updated to say there is no in-app Settings or Privacy
  screen, that reminders are always on with permission requested on Start trip
  / I'm waiting, and the two manifest reasons. `Resources/PrivacyInfo.xcprivacy`
  is kept.

## 4. Orientation warning fix

- Added `UIRequiresFullScreen: true` to the app’s `Info.plist` properties in
  `project.yml` while keeping portrait, landscape-left and landscape-right
  orientations, and regenerated the Xcode project. The built app’s
  `Info.plist` contains `UIRequiresFullScreen = true` and the three
  orientations.
- **Before:** the Round 13 Release build emitted
  `All interface orientations must be supported unless the app requires full
  screen`.
- **After:** the unsigned Release build for `generic/platform=iOS` succeeded
  with **no warnings** (`grep -E "warning:|error:"` on the build log returned
  nothing), so the orientation warning is gone.
- **Landscape check (real screenshot, checked):** on the iPhone 18 Pro
  simulator in landscape-left, the map fills the screen, the four glass
  controls sit in one unclipped row at the top, and the compact layout uses
  the right-hand side sheet with the search card. The screenshot imported by
  the temporary UI check is saved upright as `docs/shot-r14-landscape.jpg`
  (1600×736, real simulator capture, inspected before committing).
- The check was run through a temporary XCUITest that set
  `XCUIDevice.shared.orientation = .landscapeLeft` and attached
  `XCUIScreen.main.screenshot()`; the temporary test method was then removed
  so the committed UI suite stays at its original 16 tests.

## 5. Tests and removed UI tests

- Replaced `Round8UITests.testSettingsOpensPrivacyScreen` with
  `testMapControlsHaveNoSettingsOrPrivacyEntry`: it verifies the four map
  controls exist, are at least 44×44 pt, share one row, and that the gear
  button, settings-privacy link and Privacy screen do not exist (plus a real
  screenshot attached by the test run).
- Added `TripCoordinatorTests.remindersScheduleWithoutStoredSettings`
  (Swift Testing): with an empty `UserDefaults`, nothing is scheduled before
  permission, then a reminder is scheduled after permission with no settings
  key written.
- Added `DecisionLogTests.testPersonalisationIsOnByDefaultAndIgnoresLegacyStoredOff`
  (XCTest): personalisation is enabled by default and remains enabled even when
  the removed legacy key stores `false`.
- Removed tests (all tied directly to the deleted Settings/Privacy UI):
  - `PersonalisationObservationTests.testChangingSettingsInvalidatesObserversOfTheSettingsSummary`
    (entire `Tests/PersonalisationObservationTests.swift` file) — observed the
    deleted Settings summary getters.
  - `TripCoordinatorTests.remindersSetting` — tested the removed Settings
    toggle and its persistence; replaced by `remindersScheduleWithoutStoredSettings`.
  - `TripCoordinatorTests.disabledAndArrivalCancel` — tested switching
    reminders off; replaced by `emptyPlanCancelsReminders` (the arrival-plan
    protection is still covered by `reminderLifecycle` and
    `TripReminderSchedulerTests`).
  - `DecisionLogTests.testPersonalisationTogglePersists` — tested the removed
    toggle; updated in place to
    `testPersonalisationIsOnByDefaultAndIgnoresLegacyStoredOff`.
- Updated localisation tests rather than deleting them:
  `LocalizationTests.italianCatalogCoversRoundSixStrings` no longer asserts
  the deleted “Trip reminders” / “Notifications” Settings keys, and
  `privacyAndRouteOptionStringsLocalised` was renamed
  `routeOptionStringsLocalised` and now checks only the remaining
  “SUGGESTED” route-option string (all privacy-screen strings were deleted).

## 6. Verification

- `xcodegen generate`: clean (regenerated after the `project.yml` orientation
  change and the deleted source files).
- `./scripts/lint.sh`: exit 0 (SwiftLint is installed and ran with `--strict`).
- **First full test run after the changes:** all unit and UI tests passed
  except seven Swift Testing assertions (2 + 5) in `LocalizationTests` that still
  expected strings deleted with the Settings/Privacy screens. Those
  expectations were removed (see §5); this was a test-cleanup failure, not a
  product failure.
- **Two consecutive full runs after that cleanup** (`xcodebuild … test`,
  Debug, iPhone 18 Pro simulator `D2500FA1-…`, `CODE_SIGNING_ALLOWED=NO`):
  - Run 1: `** TEST SUCCEEDED **` — XCTest **190 tests, 0 failures**; Swift
    Testing **127 tests in 25 suites passed**; XCUITest **16 tests, 0
    failures**.
  - Run 2: `** TEST SUCCEEDED **` — XCTest **190 tests, 0 failures**; Swift
    Testing **127 tests in 25 suites passed**; XCUITest **16 tests, 0
    failures**.
  - UI breakdown (16): `MapSmokeUITests` 2, `Round11UITests` 2,
    `Round7UITests` 6, `Round8UITests` 6 (including the rewritten
    `testMapControlsHaveNoSettingsOrPrivacyEntry`). No flake occurred in
    either run.
- **Debug app** (`-scheme HowToGo -configuration Debug`,
  `generic/platform=iOS Simulator`): `** BUILD SUCCEEDED **`; no compiler
  warnings (only the pre-existing `appintentsmetadataprocessor` “Metadata
  extraction skipped” note).
- **Widget** (`HowToGoWidgets`, Debug, simulator): `** BUILD SUCCEEDED **`,
  no warnings.
- **Watch** (`HowToGoWatch`, Debug, watchOS simulator): `** BUILD SUCCEEDED **`,
  no compiler warnings (same pre-existing AppIntents note).
- **Unsigned Release** (`-scheme HowToGo -configuration Release
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`):
  `** BUILD SUCCEEDED **`, **zero warnings**; the Round 13 orientation
  warning is gone.
- **Privacy manifest in built products:** both
  `HowToGo.app/PrivacyInfo.xcprivacy` and
  `HowToGo.app/PlugIns/HowToGoWidgets.appex/PrivacyInfo.xcprivacy` contain
  `NSPrivacyAccessedAPICategoryUserDefaults` with reasons `CA92.1` and
  `1C8F.1` (checked with `PlistBuddy` on the Debug widget build products).
- **Landscape visual check:** real simulator screenshot inspected and saved
  as `docs/shot-r14-landscape.jpg` (see §4). `docs/` is 1.4 MB, under the
  2 MB limit.
- **Dead-code check:** grep over `Sources`, `Tests` and `UITests` finds no
  remaining `SettingsView`, `PrivacyView`, `isShowingSettings`, `openSettings`,
  `remindersEnabled`, `tripRemindersEnabled` or `personalisationEnabled`
  references (only the system `UIApplication.openSettingsURLString` shortcut
  for iOS Settings and the negative UI-test assertions). Periphery is not
  installed in this environment, so no Periphery scan was run.

## What remains unverified (honest)

- Physical device: no real iPhone/Apple Watch prompt flow, real GPS, live
  BusOne feed, Lock Screen/Dynamic Island or Watch connectivity on hardware.
- Code signing, archive/export, TestFlight/App Store upload and App Store
  Connect answers were not exercised; Release was compiled unsigned.
- VoiceOver/Switch Control and a full Dynamic Type pass on device were not
  performed; the landscape check was visual on the simulator only.
