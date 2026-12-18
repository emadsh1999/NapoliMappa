# Round 8 — Release blockers, reliable routes and real trip navigation

Branch `opencode-round8`, based on `opencode-round7` (`55caa19`).
`main` stays untouched at `bbcb7134554fcab27868eba1a2dca2808da2373d`; only
`opencode-round8` is pushed.

Every step is built, linted and tested (unit + UI) with the widget and watch
schemes built, and must add zero new compiler warnings. One commit per step:

| Step | Commit | Title | Tests after step |
| --- | --- | --- | --- |
| 1 | this commit | Fix release blockers and keep foreground location live for open route cards | 137 XCTest + 64 Swift Testing (12 suites) + 9 XCUITests |

## Skills

Loaded before any Round 8 code/UI work: **`apple-design`** (HIG references and
review modes) and **`swiftui-expert`**. No required skill was left unloaded.
Each step starts with the one-line rule applied and ends with a short HIG +
SwiftUI review of the changed files and the fixes made.

| Step | Rule applied | HIG + SwiftUI review of changed files |
| --- | --- | --- |
| 1 | HIG — surface capabilities, truthful permissions and live feedback that match user expectations; SwiftUI — keep state changes explicit and testable rather than hidden in lifecycle side effects. | **HIG:** location now has three honest, documented modes (idle one-shot, foreground route card, followed trip) instead of requesting background tracking for a simple place card; the open place card shows a live distance/walk estimate while foreground updates run; Time Sensitive is declared only where used (arriving vehicle alerts); version and export-compliance answers are embedded so TestFlight/App Store Connect do not block. **SwiftUI/model:** every `CLLocationManager` switch goes through one `LocationMode` table; `setForegroundTracking` is idempotent so `refresh()` cannot restart updates on every tick; backgrounding always turns foreground-only updates off while an active trip keeps its own background updates; the simulated-walk UI test uses real Core Location. No outstanding findings. |

## Step 1 — Release blockers and foreground location

### Root causes and fixes

| Problem | Root cause | Fix |
| --- | --- | --- |
| Arriving-vehicle reminders lose Time Sensitive treatment | `Support/HowToGo.entitlements` only declared App Groups; the app never requested `com.apple.developer.usernotifications.time-sensitive`. | Added `com.apple.developer.usernotifications.time-sensitive = true` to `Support/HowToGo.entitlements`; `LiveActivityWiringTests.testTimeSensitiveNotificationCapabilityIsDeclared` guards it. |
| GPS can freeze while following a trip | `LocationProvider` left Core Location's default automatic pause on. A vehicle waiting at a stop looks stationary, so iOS can pause updates. | Centralised every switch in `LocationMode` (`Sources/Data/LocationProvider.swift`). `configureTripTracking()` applies `.trip` (`pausesLocationUpdatesAutomatically = false`, background updates on); `endTripTracking()` applies `.idle` (`pausesLocationUpdatesAutomatically = true`, background updates off). `HeatPolicyTests.trackingPauseSwitches` asserts the mapping and that `endTripTracking()` returns to idle. |
| App Store Connect export-compliance prompt | No `ITSAppUsesNonExemptEncryption` key existed in the three Info plists or `project.yml`, and version numbers were hardcoded to 1.0/1. | Added `ITSAppUsesNonExemptEncryption = false` to `Support/Info.plist`, `Support/HowToGoWidgets-Info.plist`, `Support/HowToGoWatch-Info.plist` and the XcodeGen properties. Plists now use `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`. `project.yml` sets `MARKETING_VERSION = 0.2.0`, `CURRENT_PROJECT_VERSION = 2` for app, widget and watch. `scripts/bump-build.sh` increments only the build number across all three targets and regenerates the project (`--dry-run`, `--no-generate` supported). Built app product reports `0.2.0` / `2` / `false`. |
| Round 7 report leftover | `REPORT7.md` still contained "Step 7 final verification will be inserted here after it is run:". | Removed the placeholder line; the real Step 7 output remains in place. |
| No live position while a place/route/directions card is open | `AppModel.setSceneActive` only took a one-shot idle fix; continuous tracking existed solely for a followed trip. A place card therefore never refreshed its walking distance and the dot stayed stale. | Added `LocationMode.foreground`: `.otherNavigation`, nearest-ten-metres accuracy, **12 m** filter (within 10–15 m), automatic pause off, no background updates, no background indicator. `AppModel.updateLocationTracking()` turns it on only when `isSceneActive && hasRouteContext` (searched place card, destination card, directions sheet, route plan/journey/overlay or planning). Backgrounding clears it while an active trip keeps background tracking. `endTripTracking()` falls back to foreground mode if a route card is still open, otherwise idle. |
| Place card did not show walking time | Only directions had walking legs; the place card showed subtitle only. | Added `searchedPlaceDistanceMeters` / `searchedPlaceWalkText` on `AppModel` and the "distance · about N min walk" caption under the place card (`place-walk` identifier). A 25 m move (throttled to one re-plan per 10 s) refreshes directions while preserving the chosen journey by id. Debug map status now reports `user=lat,long walk=m`. |
| Foreground tracking could restart every refresh tick | `refresh()` calls the tracking updater repeatedly. | `setForegroundTracking` is stateful and idempotent: it only starts on the idle→foreground edge, only stops/requests an idle fix on the foreground→idle edge, and ignores calls while a trip is tracking. `setSceneActive` explicitly passes `requestIdleFix: false` when backgrounding. |

### Verification — Step 1 (real command output)

`/tmp/r8-verify.sh step1` runs `xcodegen generate`, `./scripts/lint.sh`, the
full `HowToGo` test action (unit + UI tests), then widget and watch scheme
builds:

```text
== xcodegen ==
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/emad/Desktop/NapoliMappa/HowToGo.xcodeproj
== lint ==
lint exit=0
== test ==
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.026 (0.028) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.015 (0.016) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.003 (0.004) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.512 (0.512) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.004 (0.006) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 1.165 (1.167) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.140 (0.142) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.007 (0.008) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.034 (0.034) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.176 (0.177) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.016 (0.018) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.006 (0.007) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.429 (0.429) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.003 (0.004) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.557 (0.557) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.008 (0.009) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.004 (0.005) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.003 (0.004) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.005 (0.007) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.004 (0.005) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.007 (0.008) seconds
	 Executed 137 tests, with 0 failures (0 unexpected) in 3.360 (3.387) seconds
	 Executed 137 tests, with 0 failures (0 unexpected) in 3.360 (3.387) seconds
2026-12-18 15:10:10.335829+0100 HowToGo[40919:2211005] [MKCoreLocationProvider] CLLocationManager(<CLLocationManager: 0x10c60c910>) for <MKCoreLocationProvider: 0x1036b7180> did fail with error: Error Domain=kCLErrorDomain Code=0 "(null)"
✔ Test run with 64 tests in 12 suites passed after 0.877 seconds.
	 Executed 2 tests, with 0 failures (0 unexpected) in 24.278 (24.281) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 79.686 (79.691) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 121.926 (121.937) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 121.926 (121.938) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-18 15:12:26.094 appintentsmetadataprocessor[41706:2222036] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-18 15:12:39.890 appintentsmetadataprocessor[42108:2224338] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step1 lint=0 test=0 widget=0 watch=0
```

Interpretation of the counts:

- **137 XCTest** = 134 from Round 7 + 3 new in `LiveActivityWiringTests`
  (Time Sensitive entitlement, encryption/version declarations, build script).
- **64 Swift Testing in 12 suites** = 62 from Round 7 + `trackingPauseSwitches`
  and `routeContextCadence` (plus the existing `locationPolicy` test now also
  asserts the foreground mode constants).
- **9 XCUITests** = 8 from Round 7 + `Round8UITests.testOpenPlaceCardReceivesSimulatedForegroundWalk`.
- `MKCoreLocationProvider ... did fail with error: kCLErrorDomain Code=0` is
  MapKit's own tile/location provider log line in the simulator; the test
  result is **SUCCEEDED** and it is not a compiler warning.
- Widget/watch builds only show the pre-existing `appintentsmetadataprocessor`
  warning; the app test build adds no compiler warnings.

`scripts/bump-build.sh` was also exercised on a temporary copy of
`project.yml`:

```text
build number -> 3 (3 targets)
build number 4 (dry run, 3 targets)
MARKETING_VERSION count: 3
CURRENT_PROJECT_VERSION values: ['3']
only build number changed: True
original build: ['2']
```

### Simulated walk — UI test evidence

`UITests/Round8UITests.swift` launches without `SKIP_LOCATION`, resets location
authorization, grants "Allow While Using App", opens the Dante place card, and
drives `XCUIDevice.shared.location` along three points walking toward Dante:

- initial simulated position `40.8437, 14.2527` → place card opens, foreground
  mode starts, `walk≈599 m`;
- step 1 `40.8450, 14.2515` → map status `user=` updates, `walk` drops by >100 m;
- step 2 `40.8465, 14.2506` → `user=` updates again, `walk` drops by >80 m;
- press Home → app state becomes `runningBackground`; while backgrounded the
  simulated position moves to `40.8478, 14.2499`; on `activate()` foreground
  updates resume and `walk` drops by >60 m again (no trip was started).

Targeted run:

```text
Test Case '-[HowToGoUITests.Round8UITests testOpenPlaceCardReceivesSimulatedForegroundWalk]' passed (16.771 seconds).
** TEST SUCCEEDED **
```

### Unverified on the simulator (Step 1 scope)

- No physical iPhone: real GPS accuracy, `pausesLocationUpdatesAutomatically`
  behavior on a real stationary vehicle, and real battery impact are not
  measured. The switch itself is unit-tested at the `LocationMode` /
  `LocationProvider` seam.
- Time Sensitive notification delivery requires a signed build with the
  capability enabled on the App ID (see portal steps in the final section).
- Backgrounded "no updates" is proven by the mode transition code and policy
  tests; the UI test observes resume-after-activation, not the Core Location
  radio directly.
