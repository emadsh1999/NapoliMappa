# Round 8 — Release blockers, reliable routes and real trip navigation

Branch `opencode-round8`, based on `opencode-round7` (`55caa19`).
`main` stays untouched at `bbcb7134554fcab27868eba1a2dca2808da2373d`; only
`opencode-round8` is pushed.

Every step is built, linted and tested (unit + UI) with the widget and watch
schemes built, and must add zero new compiler warnings. One commit per step:

| Step | Commit | Title | Tests after step |
| --- | --- | --- | --- |
| 1 | `9b4939d` | Fix release blockers and keep foreground location live for open route cards | 137 XCTest + 64 Swift Testing (12 suites) + 9 XCUITests |
| 2 | `100783b` | Keep route options stable, hide learning and add privacy | 142 XCTest + 65 Swift Testing (12 suites) + 11 XCUITests |
| 3 | `52bc035` | Start trip + real trip navigation | 152 XCTest + 65 Swift Testing (12 suites) + 12 XCUITests |
| 4 | `c75a755` | Redesign Live Activity and Dynamic Island | 160 XCTest + 66 Swift Testing (12 suites) + 12 XCUITests |
| 5 | this commit | Keep the user marker visible and follow the rider | 169 XCTest + 66 Swift Testing (12 suites) + 13 XCUITests |

## Skills

Loaded before any Round 8 code/UI work: **`apple-design`** (HIG references and
review modes) and **`swiftui-expert`**. No required skill was left unloaded.
Each step starts with the one-line rule applied and ends with a short HIG +
SwiftUI review of the changed files and the fixes made.

| Step | Rule applied | HIG + SwiftUI review of changed files |
| --- | --- | --- |
| 1 | HIG — surface capabilities, truthful permissions and live feedback that match user expectations; SwiftUI — keep state changes explicit and testable rather than hidden in lifecycle side effects. | **HIG:** location now has three honest, documented modes (idle one-shot, foreground route card, followed trip) instead of requesting background tracking for a simple place card; the open place card shows a live distance/walk estimate while foreground updates run; Time Sensitive is declared only where used (arriving vehicle alerts); version and export-compliance answers are embedded so TestFlight/App Store Connect do not block. **SwiftUI/model:** every `CLLocationManager` switch goes through one `LocationMode` table; `setForegroundTracking` is idempotent so `refresh()` cannot restart updates on every tick; backgrounding always turns foreground-only updates off while an active trip keeps its own background updates; the simulated-walk UI test uses real Core Location. No outstanding findings. |
| 2 | HIG — keep user choices visible and stable, and state privacy in plain language; SwiftUI — drive list order/selection from an explicit pure policy and expose real selected state to accessibility. | **HIG:** a tapped route expands its itinerary in place, keeps the sheet open, and never hides or consumes another option; the chosen row has a clear accent border and stays selected through live polls; only the first row can show “Suggested” and only when it is not already “Fastest”; learning labels, reasons and counts are gone from route screens; Settings opens with a plain-language Privacy link and keeps opt-out/reset/delete controls. **SwiftUI/model:** `RouteOptionOrder.merge` is a pure value-type policy tested independently, never drops an ID, refreshes by ID, and only moves the top suggestion when explicitly asked; `AppModel` uses it for live rerank, walking refinement and timer refresh; `TransitJourneyRow` exposes `.isSelected` and an accessibility value; route rows use a dedicated `route-option-` identifier so map overlay IDs cannot collide. No outstanding findings. |
| 3 | HIG — one clear current instruction at a glance, confirm early trip end; SwiftUI — pure testable state machine driving UI. | **HIG:** the compact card leads with one large current instruction (“Walk 5 min to TOLEDO”), a quieter next instruction (“Board line L1 at TOLEDO, 12:08 (8 min)”), then turn hint, progress bar + percent, and a full-width 44 pt End trip button; states are never colour-only (off-route and missed-bus have icons + words), VoiceOver gets “Arrival time, HH:mm” as label + value, and ending before arrival uses a destructive alert with “Keep going” vs “End anyway”. **SwiftUI/model:** `TripNavigator` is a pure `Sendable` value state machine (`advance`) with edge-event output; the card renders `navigationInstruction` only and has no scheduling/GPS logic; automatic phase/leg changes drive focus and reminders from one place; the alert replaced `confirmationDialog` after the simulator accessibility tree showed the cancel action missing from the dialog. No outstanding Step 3 findings. |
| 4 | **apple-design (HIG)** — glanceable Live Activity: one current instruction, self-updating countdown, readable line badge, Dynamic Type/Always-On; **widgets** skill — Live Activity phases, `Text(timerInterval:)`, `staleDate`, finish on arrival, interactive `LiveActivityIntent`; **swiftui-expert** — pure builder/change tests. | **HIG:** the Lock Screen card now leads with the real `TripNavigator` instruction (“Get off at Museo”), a quieter next step, a large countdown that is a system timer rather than pushed updates, a thin whole-trip progress bar with percent, boarding → alighting stops, LIVE/SCHEDULED/STALE status, and an interactive **End trip** button. The line badge uses black text on bright/yellow lines and white on dark lines over the raw line hue; keyline/progress darken bright hues on light cards. The arrived state swaps the countdown for a checkmark; Always-On dims and drops the “Updated” time. **SwiftUI/widgets:** one `ContentState` (new optional `nextStep`/`progress`/`countdown`/`modeSymbol`) feeds Lock Screen, expanded/compact/minimal Dynamic Island and watch; `TripActivityChange` ignores progress/countdown/time ticks so the 15 s throttle is never bypassed; arrival calls `finish` once with final arrived content and `.after(60 s)` dismissal, and terminal state prevents restart; `EndTripIntent: LiveActivityIntent` writes a one-shot App Group request consumed by `AppModel.refreshLiveActivity`, then ends activities and removes pending `howtogo.` notifications. Previews cover walking, waiting, on board, transfer, final walk/arriving and arrived in light/dark plus Always-On and Dynamic Island expanded/compact/minimal. No outstanding Step 4 code findings; hardware rendering remains unverified. |

| 5 | **apple-design (HIG)** — a persistent, unambiguous “you are here” marker and predictable camera control; **swiftui-expert** / MapKit — keep marker/camera decisions in a pure testable policy and never hide the user’s own position. | **HIG:** the rider’s avatar is never hidden, before/during/after a followed trip; riding changes it to a green ring + slightly larger avatar rather than removing it; a heading cone (when Core Location supplies a valid course) and a quiet accuracy circle make position and confidence legible; the followed vehicle is distinct with a green ring, white-on-green route label and location badge so rider and bus cannot be confused; when a fix briefly disappears the last known position stays on the map with a neutral searching badge and a “Searching for location…” pill, never a blank map; Recenter keeps the familiar 44 pt glass control and reports its state in accessibility. **SwiftUI/MapKit:** `UserLocationPresentation`/`MapFollowPolicy` are pure, testable value policies; annotations draw above route overlays and stop labels use a higher z-priority than the person marker; the camera follows the rider (not the vehicle) during a trip, stops fighting user pan/pinch gestures, and resumes on Recenter; the accuracy `MKCircle` is inserted underneath route polylines/annotations. No outstanding Step 5 findings. |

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

## Step 2 — Stable route options, invisible learning and privacy

Rule applied: **HIG** — user choices stay visible and selected until another pick,
and privacy is stated plainly; **SwiftUI** — list order/selection is driven by an
explicit pure policy and real accessibility state, not hidden side effects.

### Root causes and fixes

| Problem | Root cause | Fix |
| --- | --- | --- |
| Tapped route option disappeared or jumped when live data refreshed | `TransitJourneyPlanner.rank` first filtered through `PersonalisationPolicy.reasonableSet`, capped each line sequence at 2 visible rows, and stopped after 6 results; `planOnce` also wrapped the ranking in `SensibleRoutePolicy.preferFewerTransfers`. `AppModel.rerankTransitJourneys()` and `rerankAfterWalkingRefinement()` then replaced `transitJourneys = ranked`, so a 15 s live poll or walking refinement could delete the tapped journey or move it; the selected copy was refreshed only if its id survived. | `TransitJourneyPlanner.rank` now ranks **every** offered journey and returns all of them; `PersonalisationPolicy.suggest` only chooses which option leads and never filters (`reasonableSet` remains only for replay/tests); removed the transfer wrapper in `planOnce`. New pure `RouteOptionOrder.merge(previous:reranked:moveSuggestionToTop:)` keeps existing rows in place, refreshes values by journey id, keeps any old option missing from a rerank, appends new ids, and only moves the reranked top suggestion to index 0 when explicitly requested. `AppModel.applyRerankedOptions` uses it for 15 s reranks and walking refinements and updates `selectedJourney` by id; a fresh plan resets the list so the initial suggestion order is installed; the 120 s reopen refresh preserves `selectedJourney?.id`; `selectJourney` ignores a re-tap of the same option and keeps the sheet open. |
| Tapping an option hid other choices or lost the highlight | Selection was not exposed to accessibility as selected; the tapped row expands inside a `LazyVStack`, and row identifiers shared the `journey-` prefix with map overlay IDs (`journey-<id>-focus-…`), so a `journey-` query counted overlay elements and could not prove options survived. | Selected row is drawn with an accent border and expanded `TransitItinerary` with “Show on map”; row now exposes `.accessibilityValue("Selected")` and `.accessibilityAddTraits(.isSelected)` and uses `route-option-<journey.id>`. UI test captures all realised row ids before tapping, checks every id still exists after the tap, checks selection moves on a second pick, and verifies all options remain. |
| Learning shown in the main route UI | `DirectionsView` displayed “Learning your preferences… / Sensible routes…”; `TransitJourneyRow` showed “Best for you” plus personalisation reason badges; `MapCardView` showed “BEST FOR YOU” and reason; `OffersView` showed Core ML/recorded-trip footer and “PREFERRED”. | Removed the learning headers, reasons and count labels from all route screens (`DirectionsView`, `TransitJourneyRow`, `MapCardView`, `OffersView`). Rows and map cards now show only “Fastest” or “Suggested”, and `Suggested` only on the first row; Offers footer is neutral (“Ranked on this iPhone…”). Settings still contains the on-device toggle/reset/delete controls and now explains that choices can only move one option to the top and all options stay. |
| No privacy statement or App Privacy answers | There was no `docs/PRIVACY.md`, no in-app Privacy screen, and the location purpose string did not mention trip following. | Added `docs/PRIVACY.md` and `Sources/Features/PrivacyView.swift`, linked from the **first** Settings section (`settings-privacy-link`, `privacy-screen`). Covers location modes, saved places/recent searches/decision log retention and on-device controls, local notifications and ActivityKit updates, exact network requests, no account/ads/tracking/analytics, App Store Connect App Privacy answers, and change procedure. Updated `NSLocationWhenInUseUsageDescription` in `project.yml`/`Support/Info.plist` to mention following a trip. Added Italian translations for every new string and a Swift Testing check. |
| Privacy claim about BusOne search queries did not match code | The requested wording said destination/stop queries are sent to BusOne, but a full source audit found only two fixed GTFS-RT `GET` requests (`proxy.busone.app/anm/gtfs-rt/vehicle-positions.json` and `trip-updates.json`) with `Accept`, `X-BusOne-Client`, `X-BusOne-Use: personal` and `User-Agent`; there are **no** query parameters or request body and no destination/stop query client. | Documented the exact truth in `docs/PRIVACY.md` and the in-app screen: live bus data is requested from BusOne for personal use, **no** location/destination/stop/account/device ID is sent, and destination/stop matching and timetable planning are on-device against the bundled dataset. MapKit searches/routes are separately named as Apple requests. This is flagged in the privacy doc as a future update point if a BusOne query endpoint is ever added; no false claim was added. |

### Tests and evidence

- `Tests/RouteOptionOrderTests.swift` (5 new XCTest): rerank keeps every row in
  place and refreshes changed values; a missing old option is kept rather than
  dropped; only the top suggestion moves when allowed; only the first row can
  show “Suggested”; and after **60 recorded choices** over 4 options,
  `TransitJourneyPlanner.rank` returns all 4 options with exactly one `isRecommended`
  and one `isFastest`.
- `PersonalisationPolicyTests.testBusLoverWithMetroClearlyBetterGetsMetroFirst`
  now asserts the habitual bus remains in the list behind the clearly faster
  metro instead of being filtered out.
- `LocalizationTests` adds a Swift Testing check for the Italian Privacy/route
  strings.
- `UITests/Round8UITests` adds two end-to-end tests (real simulator UI):
  - `testTappingARouteOptionKeepsEveryOptionAndSelection`: opens Garibaldi
    transit options, captures 7 realised row ids, taps the 7th option, asserts
    it is selected and all 7 ids still exist and none disappeared (the list
    reports 12 realised rows afterwards, proving no option was dropped), then
    picks the first option and asserts selection moved with all ids still
    present. Screenshot shows the first row expanded with the accent border and
    all other rows below.
  - `testSettingsOpensPrivacyScreen`: opens Settings, taps Privacy, verifies the
    screen identifier, no-account/no-ads text, Location section, scrolls to
    “What leaves your iPhone”, and verifies the exact `proxy.busone.app` wording.

Counts after Step 2: **142 XCTest** (+5), **65 Swift Testing in 12 suites**
(+1), **11 XCUITests** (+2).

### Verification — Step 2 (real command output)

`/tmp/r8-verify.sh step2` runs `xcodegen generate`, `./scripts/lint.sh`, the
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
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.003 (0.004) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.527 (0.527) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.005 (0.006) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 1.253 (1.255) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.149 (0.150) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.007 (0.009) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.034 (0.034) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.164 (0.165) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.072 (0.073) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.028 (0.029) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.005 (0.006) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.419 (0.419) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.013 (0.014) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.509 (0.510) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.010 (0.011) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.003 (0.006) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.005 (0.005) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.015 (0.019) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.005 (0.006) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.006 (0.007) seconds
	 Executed 142 tests, with 0 failures (0 unexpected) in 3.531 (3.562) seconds
	 Executed 142 tests, with 0 failures (0 unexpected) in 3.531 (3.563) seconds
2026-12-18 15:35:21.895793+0100 HowToGo[47565:2294759] [MKCoreLocationProvider] CLLocationManager(<CLLocationManager: 0x10c6308f0>) for <MKCoreLocationProvider: 0x1036af240> did fail with error: Error Domain=kCLErrorDomain Code=0 "(null)"
✔ Test run with 65 tests in 12 suites passed after 0.939 seconds.
	 Executed 2 tests, with 0 failures (0 unexpected) in 23.538 (23.543) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 78.532 (78.537) seconds
	 Executed 3 tests, with 0 failures (0 unexpected) in 41.128 (41.132) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 143.197 (143.214) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 143.197 (143.216) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-18 15:37:57.378 appintentsmetadataprocessor[48390:2304608] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-18 15:38:08.658 appintentsmetadataprocessor[48746:2306327] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step2 lint=0 test=0 widget=0 watch=0
```

- `MKCoreLocationProvider ... did fail with error: kCLErrorDomain Code=0` is the
  same benign MapKit simulator log line as Step 1; `** TEST SUCCEEDED **`.
- Widget/watch builds only emit the pre-existing `appintentsmetadataprocessor`
  warning; `lint exit=0`, `test exit=0`, `widget exit=0`, `watch exit=0`.
- Targeted UI retry output before the full run:
  `testSettingsOpensPrivacyScreen ... passed (13.349 seconds)` and
  `testTappingARouteOptionKeepsEveryOptionAndSelection ... passed (9.418 seconds)`;
  the full Step 2 run passed both in 13.621 s and 10.209 s respectively.

### Unverified / limitations (Step 2 scope)

- No physical iPhone: real 15 s BusOne poll cadence and real MapKit walking
  refinement were not observed on hardware. Unit tests explicitly merge reranks
  and walking updates, and the simulator UI test proves tapping/picking leaves
  all realised options present and selection moves; the 60-decision ranking test
  proves no option is filtered by learning.
- The privacy wording intentionally differs from the one requested sentence
  claiming BusOne receives destination/stop queries: the current code has no
  such request. If that product behavior is wanted later, it needs a real
  server contract and an updated `docs/PRIVACY.md` + Privacy screen before release.
- No physical device means App Group availability and real Lock Screen/Dynamic
  Island rendering remain to be checked in later steps/manual portal steps.

## Step 3 — Start trip and real trip navigation

Rule applied: **HIG** — one clear current instruction at a glance and confirm
ending early; **SwiftUI** — a pure, testable navigation state machine drives the
compact card, reminders and Live Activity inputs.

### Root causes and fixes

| Problem | Root cause | Fix |
| --- | --- | --- |
| “Follow trip” / “Follow bus” only animated position; there was no real navigation | `startTrip`/`toggleRiding` existed only as line/vehicle following; no state machine tracked walking, waiting, on-board, transfer, final walk or arrival, and no navigation card existed. | Renamed the action to **Start trip** in the destination card, tracked card and selected route row (`route-start-trip` / `trip-start-button`); starting now resets navigation, selects the focused leg, requests permissions only then, starts ride tracking and schedules reminders. The old “Stop following” / “Get off” actions are **End trip**. |
| Navigation phases depended on a clock countdown | Old `TripProgress.advance` was schedule-driven with no GPS or vehicle evidence and had no missed-bus/off-route handling. | Added pure `Sources/Models/TripNavigator.swift` with the required hysteresis thresholds (40 m boarding, 80 m alighting, 40 m destination, 60/30 m off-route, 60 m vehicle/rider tolerance, 1.6 latch exit). Walking advances only with GPS at the stop; boarding requires the followed live vehicle at the stop/within rider tolerance (scheduled fallback only when no vehicle exists and the rider is at the stop after departure); alighting requires the vehicle at the alighting stop or GPS within 80 m; arrival is terminal. Legs, arrival and reminders update from the real focused/live vehicle, not the clock. |
| No turn-by-turn walking or off-route recovery | Walking legs only had straight/polyline geometry, and nothing compared GPS to a route. | `MapKitWalkingDirectionsProvider` now extracts `MKRoute.steps` as `WalkingStep`s (instruction, distance, SF Symbol); `TripNavigator` projects GPS onto the real walking polyline, scales step progress to the geometry and shows the next turn + distance. Walking more than 60 m from a real route emits `.offRoute`; staying within 30 m clears it. `AppModel` automatically requests a new MapKit walking route from the current position (throttled to 15 s), replaces the leg geometry/minutes and clears the banner; approximate/dashed routes never produce false off-route detections. |
| Missed bus left the rider waiting forever | No check compared the live vehicle sequence with the boarding position, and there was no rebooking path. | While waiting, a vehicle whose stop sequence passed the boarding stop (or pulled away after being near) creates `MissedBusOffer` with the next scheduled departure on that route/direction/stop, or “No more departures today”. The card shows “You missed R1 at Corso A” and a **Use next departure** button; `AppModel.useNextDeparture()` replaces the ride via `TransitJourney.replacingRide(at:with:)` (shifting later legs/arrival, preserving the full leg array), resets the navigator/focus and reschedules notifications. |
| No “get off next stop” feedback, haptics or local alerts | Reminder planner only scheduled per-leg leave/arriving reminders; no navigation-edge events existed. | `TripNavigator` emits once-per-change events (`reachedStop`, `boarded`, `getOffAtNextStop`, `alighted`, `missedBus`, `offRoute`, `backOnRoute`, `arrived`). Added `TripHaptics` (soft impacts for normal transitions, warning/success notifications for off-route/missed/arrived, disabled by `DEMO_DISABLE_HAPTICS=1`) and `TripNotificationPlanner.eventPlans` producing quiet one-shot active reminders (`playsSound = false`, no Time Sensitive) with stable `howtogo.event.<journeyID>.<key>` identifiers; rebooking replaces the old event request instead of duplicating. No spoken audio is used. |
| No clear arrival state or safe early end | `isRiding` could only be toggled off silently; arrival had no explicit “You have arrived” UI. | The compact `TripNavigationCard` shows “You have arrived” with a green state and one-tap End trip; ending before arrival opens an alert “End this trip?” with **End anyway** (destructive) and **Keep going** (cancel). `endTrip()` clears navigator/progress/instruction, cancels reroute and reminder work, stops ride tracking and the Live Activity, while keeping the arrived state visible until the rider ends it. |
| New navigation copy had no Italian strings | `Localizable.xcstrings` lacked all new instruction/notification/confirmation keys. | Added 55 keys (catalog now 268 keys) with Italian translations in compact format, including positional placeholders for multi-argument formats; no existing translation was overwritten. |

### Tests and evidence

- `Tests/TripNavigatorTests.swift` (8 XCTest): clock-only walking does not
  advance and GPS at the stop latches waiting (with hysteresis); live vehicle
  boards, decrements stops, emits one `getOffAtNextStop`, alights and arrives
  with the exact required copy (“Walk 5 min to Corso A”, “Board line R1 at
  Corso A, 08:00 (10 min)”, “Stay on for 2 stops”, “Get off at the next stop”,
  “You have arrived”); scheduled fallback only after departure; missed bus
  offers the 09:00 next departure (“You missed R1 at Corso A” / “Next departure
  at 09:00 (68 min)”) and “No more departures today” with no later run; real
  walking polyline gives steps/progress, enters off-route >60 m once and clears
  within 30 m with `backOnRoute`; final walk reaches the destination and arrival
  is terminal; two-ride transfer walks to R2 with transfer instructions;
  `replacingRide` shifts later legs/arrival/wait minutes and ignores an
  out-of-range index.
- `Tests/WalkingRouterTests.testMapKitStepsArePreservedOnRealRoutesAndNeverOnApproximateOnes`
  (1 XCTest): MapKit steps survive on real routes, symbols map to SF Symbols,
  and approximate routes never carry steps.
- `Tests/TripNotificationPlannerTests.testEventPlansAreQuietSingleAlertsWithStableIdentifiers`
  (1 XCTest): at-stop, missed-bus, on-board, next-stop, off-route and arrived
  plans have stable identifiers, `.navigationEvent` kind, `.active`
  interruption, `playsSound == false`, and localized copy.
- `UITests/Round8UITests.testStartingATripShowsNavigationCardAndEndingAsksForConfirmation`
  (1 XCUITest): launches the real app with deterministic demo clock/location,
  opens Garibaldi transit options, selects an option, taps **Start trip**,
  asserts `trip-navigation-card`, `trip-nav-primary` non-empty (“Walk 5 min to
  TOLEDO” with real MapKit hint “Start on Via Aurelio Fierro”), “Trip progress”,
  taps **End trip**, checks the “End this trip?” alert and message, chooses
  **Keep going** (card stays), then **End anyway** (card disappears). Screenshots
  `trip-navigation-card` and `trip-end-confirmation` were exported from the test
  result and visually reviewed: the card is legible above the directions
  sheet in the compact medium detent with large current instruction, quieter
  next step, 0% progress and full-width 44 pt End trip button; the alert shows
  Keep going beside the red End anyway.

Counts after Step 3: **152 XCTest** (+10), **65 Swift Testing in 12 suites**
(unchanged), **12 XCUITests** (+1).

### Verification — Step 3 (real command output)

`/tmp/r8-verify.sh step3` runs `xcodegen generate`, `./scripts/lint.sh`, the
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
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.678 (0.679) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.007 (0.009) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 1.573 (1.574) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.184 (0.185) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.009 (0.011) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.047 (0.048) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.253 (0.254) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.100 (0.101) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.021 (0.023) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.007 (0.008) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.564 (0.565) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.003 (0.005) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.713 (0.714) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.010 (0.012) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.009 (0.011) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.005 (0.006) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.004 (0.005) seconds
	 Executed 13 tests, with 0 failures (0 unexpected) in 0.007 (0.009) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.006 (0.007) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.008 (0.009) seconds
	 Executed 152 tests, with 0 failures (0 unexpected) in 4.564 (4.601) seconds
	 Executed 152 tests, with 0 failures (0 unexpected) in 4.564 (4.604) seconds
2026-12-19 01:09:42.746538+0100 HowToGo[56880:2447984] [MKCoreLocationProvider] CLLocationManager(<CLLocationManager: 0x110e008f0>) for <MKCoreLocationProvider: 0x1072bf240> did fail with error: Error Domain=kCLErrorDomain Code=0 "(null)"
✔ Test run with 65 tests in 12 suites passed after 1.113 seconds.
	 Executed 2 tests, with 0 failures (0 unexpected) in 25.663 (25.667) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 81.430 (81.434) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 62.979 (62.983) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 170.073 (170.086) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 170.073 (170.087) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-19 01:12:49.264 appintentsmetadataprocessor[57857:2460745] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-19 01:13:00.301 appintentsmetadataprocessor[58184:2462522] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step3 lint=0 test=0 widget=0 watch=0
```

- `grep -E "warning:"` over the full test, widget and watch logs found **zero**
  compiler warnings in app/test code; only the two pre-existing
  `appintentsmetadataprocessor` messages from widget/watch remain.
- The first targeted UI run failed because SwiftUI's `confirmationDialog`
  exposed only “End anyway” in the simulator accessibility tree with no
  cancel button; replaced it with a standard `.alert` with **Keep going**
  (cancel) and **End anyway** (destructive), then the targeted and full runs
  passed. This is recorded rather than hidden because it changed the final UI.

### Unverified / limitations (Step 3 scope)

- No physical iPhone: real GPS drift, real Core Location updates while walking
  and real haptic feedback could not be felt or measured; haptic calls are
  compiled and gated, and the state transitions are covered by pure tests.
- The UI test proves the real start-trip flow, MapKit walking hint, compact
  card and end-trip confirmation on the simulator, but a complete on-board ride
  with a live ANM vehicle, missed-bus offer button, off-route automatic
  reroute and a real local notification delivery were not reproduced against
  the live feed (they are covered by deterministic unit tests with fake GPS and
  scheduled/live vehicle snapshots).
- No real notification permission/delivery on hardware; no real Lock Screen or
  Dynamic Island checks yet (Step 4 scope).

## Step 4 — Live Activity and Dynamic Island redesign

Rule applied: **apple-design (HIG)** — one clear current instruction, a
self-updating countdown and readable line colour at a glance, with Dynamic
Type/Always-On support; **widgets** — Live Activity lifecycle, `staleDate`,
interactive `LiveActivityIntent`, compact/expanded/minimal Dynamic Island;
**swiftui-expert** — pure builder/diff tests and Optional/defaulted Codable
fields so existing payloads and the watch snapshot stay compatible.

### Root causes and fixes

| Problem | Root cause | Fix |
| --- | --- | --- |
| Live Activity showed generic phase copy instead of the current instruction | `TripActivityBuilder.state` built strings from clock/leg data alone and was never passed the navigation instruction that the card and reminders already used. `TripPhase` had no final-walk case and mapped `.finalWalk` back to `.walkingToStop`. | `TripPhase` now includes `.finalWalk` (title “Final walk”, walk symbol, `isWalking`, `countsDownToArrival`). `TripActivityBuilder.state` takes an optional `TripNavigationInstruction`: `message = primary`, `nextStep = next`, `progress = progress`, `modeSymbol = symbol` (bus/tram/metro/rail/funicular/ferry icons from `TripNavigator`). Old callers still get the previous progress-based fallback so existing tests and payloads remain valid. `TripCoordinator.activityPayload` and `AppModel.activityPayload(at:)` pass `navigationInstruction`. |
| No countdown, whole-trip progress or mode/line icons | The old Lock Screen view only had a static line pill, phase, message, stops, “Updated” text and no progress or timer. | Redesigned `WidgetExtension/TripLiveActivityWidget.swift`: mode SF Symbol in a tinted rounded square, line badge in raw line colour with luminance-chosen black/white text, phase + “Leg x of y”, updated status, instruction, second-line next step, big `Text(timerInterval:countsDown:)` countdown (departure deadline while walking/waiting/transfer, arrival while on board/final walk, checkmark on arrived), full-width 4 pt progress bar + percent, stops, LIVE/SCHEDULED/STALE badge and End trip button. A `GeometryReader` capsule renders `progressFraction` and copy falls back safely when new Optional fields are nil. |
| Countdown ticks or progress would defeat the low update rate | `TripActivityChange.isMeaningful` compared `minutesToDeparture` and did not know the new instruction/next-step/mode fields; a timer tick would otherwise need pushes every second. | `TripActivityChange.isMeaningful` now compares phase, line, stops, message, `nextStep`, `modeSymbol`, realtime flag and leg numbering, and deliberately ignores `progress`, `countdown`, `minutesToDeparture`, `stopsAway` and `updatedAt` timestamps. The timer is rendered by WidgetKit from `Text(timerInterval: state.updatedAt...target)` using the existing `staleDate`; the coordinator throttle remains ≤1 update per 15 s or immediately on instruction/phase change. |
| Activity stayed alive after arrival | `TripCoordinator.updateLiveActivity` returned `true` on `.arrived` but kept updating the activity; `TripLiveActivityController` had no timed finish. | Added `finish(state:staleDate:dismissAt:)` to `TripLiveActivitySink`/`TripLiveActivityController` using `activity.end(ActivityContent(...), dismissalPolicy: .after(dismissAt))`. On arrival the coordinator finishes once with the final arrived state at `now + 60 s`, remembers the terminal arrived phase so repeating payloads never restart/finish again, and `AppModel` stops background location on arrival. Cancellation/reset/journey change still call `end()` immediately (`.immediate`) and clear state. |
| No interactive end without opening the app | Live Activity only offered a deep link; no `AppIntents`/`LiveActivityIntent` existed and the widget target could not share app state. | Added `Sources/Features/TripEndIntent.swift` (`EndTripIntent: LiveActivityIntent`, iOS 17 target) and `Sources/Models/TripEndRequest.swift` (one-shot timestamp in App Group defaults under new `StorageKey.tripEndRequestedAt`). The intent writes the request, ends all `TripActivityAttributes` activities immediately and removes pending `howtogo.` notifications; `AppModel.refreshLiveActivity` consumes the request and ends only a trip started before the request (`rideStartedWall`). `TripEndIntent`/`TripEndRequest` are compiled into both app and widget targets in `project.yml`. |
| Widget labels were English-only and the Lock Screen lacked previews/Always-On/Dynamic Type polish | Widget target did not include the string catalog, fonts were fixed and the widget had a single hard-coded colour mapping (no countdown/progress/previews/luminance handling). | Added `Resources/Localizable.xcstrings` to `HowToGoWidgets` and added 14 new en/it keys (catalog now 282 keys: phase titles, countdown captions, leg/stops/updated strings, status words, widget home labels). Semantic fonts scale with Dynamic Type; at accessibility sizes the countdown/progress stack vertically; `@Environment(\.colorScheme)` selects light/dark palettes; `@Environment(\.isLuminanceReduced)` dims the always-on card and hides the “Updated” time. Previews cover six states × light/dark (12 Lock Screen previews) plus Always-On and Dynamic Island `.expanded`/`.compact`/`.minimal` and `.content` previews. Dynamic Island uses `@available(iOS 27.0, *)` `isDynamicIslandLimitedInWidth` to fall back from a 56 pt timer to a mode symbol in limited-width compact slots. |

### Tests and evidence

- `Tests/TripActivityTests.swift` (now 19 XCTest, +8):
  `testNavigationInstructionDrivesInstructionNextStepProgressAndMode` checks
  primary/next/symbol/progress/arrival/countdown/leg fields from a real
  `TripNavigationInstruction`; `testCountdownTargetDependsOnPhase` checks
  walking/waiting/transfer count down to departure, on board/final walk to
  arrival, and arrived has no countdown (`progress == 1`);
  `testFinalWalkIsWalkingButNotArrived` covers the new `TripPhase`;
  `testOnlyInstructionAndPhaseChangesAreMeaningfulWhileProgressIsNot` proves
  progress/countdown/time/stops-away drift is not meaningful while next-step,
  mode and phase changes are; `testTripEndRequestIsConsumedOnce` covers the
  one-shot App Group signal; `testInteractiveEndTripIntentIsAWiredLiveActivityIntent`
  and `testWidgetIsLocalizedForEveryNewLiveActivityLabel` guard the intent,
  target sources and 15 localized keys; `testLiveActivityWidgetUsesSelfUpdatingTimerProgressAndPreviews`
  guards `Text(timerInterval:countsDown:)`, `progressFraction`,
  `Button(intent: EndTripIntent())`, luminance/colorScheme/Dynamic Type
  handling and preview declarations.
- `Tests/TripActivityTests` older count updated from 5 to 6 phases;
  `Tests/HeatPolicyTests.liveActivityMeaningfulChange` now asserts timestamp,
  ETA, progress, countdown and stops-away drift are throttled and next-step /
  phase changes are meaningful; `Tests/ModernSwiftTestingTests` includes
  `.finalWalk` in `isWalking`.
- `Tests/CoordinatorTests.swift` uses a `finishes`/`lastDismissAt`-aware
  `TestLiveActivitySink`; the throttle test now checks that arrival finishes
  once at `now + 60 s` and reports `true`, repeats are ignored, and a new
  non-arrived payload still starts a fresh activity; the clearing test still
  ends immediately.
- `Tests/LiveActivityWiringTests` continues to guard Info.plist keys,
  entitlements, bundle IDs, widget bundle membership and widget deep-link
  markers, and still passes. Counts after Step 4: **160 XCTest** (+8), **66
  Swift Testing in 12 suites** (+1), **12 XCUITests** (unchanged; full four
  UI test classes rerun by the test action).

### Verification — Step 4 (real command output)

`/tmp/r8-verify.sh step4` runs `xcodegen generate`, `./scripts/lint.sh`, the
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
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.640 (0.640) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.006 (0.007) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 1.553 (1.555) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.175 (0.177) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.008 (0.011) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 0.041 (0.042) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.217 (0.219) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.101 (0.103) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.020 (0.022) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.007 (0.009) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.548 (0.549) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.004 (0.006) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.717 (0.718) seconds
	 Executed 19 tests, with 0 failures (0 unexpected) in 0.022 (0.026) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.009 (0.011) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.004 (0.005) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.005 (0.006) seconds
	 Executed 13 tests, with 0 failures (0 unexpected) in 0.008 (0.010) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.006 (0.007) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.008 (0.010) seconds
	 Executed 160 tests, with 0 failures (0 unexpected) in 4.430 (4.469) seconds
	 Executed 160 tests, with 0 failures (0 unexpected) in 4.430 (4.470) seconds
2026-12-19 01:24:38.132090+0100 HowToGo[60461:2491039] [MKCoreLocationProvider] CLLocationManager(<CLLocationManager: 0x10d5f88f0>) for <MKCoreLocationProvider: 0x103abb180> did fail with error: Error Domain=kCLErrorDomain Code=0 "(null)"
✔ Test run with 66 tests in 12 suites passed after 1.239 seconds.
	 Executed 2 tests, with 0 failures (0 unexpected) in 25.168 (25.173) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 80.198 (80.202) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 62.585 (62.588) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 167.952 (167.964) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 167.952 (167.965) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-19 01:27:41.056 appintentsmetadataprocessor[61216:2501168] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-19 01:27:53.015 appintentsmetadataprocessor[61591:2502864] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step4 lint=0 test=0 widget=0 watch=0
```

- Widget target already carried the pre-existing
  `appintentsmetadataprocessor` “Metadata extraction skipped” warning in Step 3;
  after adding `LiveActivityIntent` the same single message remains (no new
  compiler warnings in widget, watch, app or tests). The app and test logs have
  zero compiler warnings.
- Note on the interactive button: `LiveActivityIntent` and the Lock Screen
  `Button(intent:)` compile for the iOS 17 deployment target and are wired
  through the App Group one-shot signal; see limitations below for what could
  not be exercised on hardware.

### Unverified / limitations (Step 4 scope)

- No physical iPhone: a real Lock Screen Live Activity, real Dynamic Island
  expanded/compact/minimal rendering, Always-On display dimming, real local
  notification removal after tapping End trip, and real interactive intent
  execution from the Lock Screen could not be observed. Rendering is verified
  by compiling the widget and previews (12 light/dark Lock Screen previews,
  Always-On and Dynamic Island expanded/compact/minimal previews) and by pure
  state/copy tests; the simulator did not display a real Lock Screen activity.
- `EndTripIntent` relies on the App Group (`group.com.emad.howtogo`) being
  provisioned on device; until Step 8’s manual portal steps are completed, a
  tap in the widget process still ends activities and removes pending
  notifications, but the shared “end trip” signal reaches `AppModel` only when
  the App Group container exists.
- The widget/watch scheme builds still print the pre-existing
  `appintentsmetadataprocessor` “Metadata extraction skipped, no
  AppIntents.framework dependency found” message; no new compiler warnings were
  introduced.

## Step 5 — User marker visible and camera follows the rider

Rule applied: **apple-design (HIG)** — the user's own position must stay
unmistakable and camera controls must be predictable; **swiftui-expert /
MapKit** — put marker, retention, accuracy and follow decisions into pure
testable policies and never hide the user's position.

### Root causes and fixes

| Problem | Root cause | Fix |
| --- | --- | --- |
| The user dot disappeared during a followed trip | `TransitMapView.Coordinator.updatePerson` set `personView?.setRiding(model.isRiding)` and then `personView?.isHidden = model.isRiding`; the delegate `mapView(_:viewFor:)` repeated `view.isHidden = personRiding`. Riding therefore removed the rider's own marker exactly when it mattered most. | Both hiding lines were removed. `PersonAnnotationView.setRiding(_:)` now only changes style: `.systemGreen` 4 pt border, 1.15× bubble scale and green cone/accuracy accents. `updatePerson` and `viewFor` explicitly set `isHidden = false` and `displayPriority = .required`; the rider marker is now covered by a UI test before, during and after a simulated trip. |
| Brief location loss removed the marker and gave no searching state | `updatePerson` removed `personAnnotation` and cleared `personView` whenever `userCoordinate == nil`; `AppModel` had no retained position or searching flag and `MapScreen` had no searching banner. | `AppModel` now remembers `retainedUserCoordinate` whenever a coordinate is set, exposes `displayedUserCoordinate` (live fix first, retained position fallback) and `isSearchingForUserLocation`. `updatePerson` draws the retained coordinate, styles it with the searching badge instead of removing it, and `MapScreen` shows a small “Searching for location…” pill (`banner-searching-location`). New pure `UserLocationPresentation` covers coordinate selection, searching, radius and course filtering. |
| Rider had no accuracy circle or heading cone | No accuracy overlay existed and `CLLocation.course` was never read into UI state; `PersonAnnotationView` only had a static avatar bubble. | `AppModel.locationDidChange` stores `userHorizontalAccuracy` and a validated `userCourse`; `updatePerson` draws an `MKCircle` at the displayed coordinate when horizontal accuracy is 1…250 m (wide cell fixes are omitted), inserted at overlay index 0 beneath route lines/annotations, with `MKCircleRenderer` tinted blue (idle), green (riding) or gray (searching). `PersonAnnotationView.setHeading` shows/rotates a cone only for a finite course in `[0, 360)` and otherwise hides it. |
| Camera followed the vehicle instead of the rider during a trip and could not be re-engaged after panning | `update(with:)` called `follow(annotation.coordinate)` for the focused vehicle whenever riding, had no follow on/off policy, and Recenter was disabled when only a retained position existed. | Added pure `MapFollowPolicy.followsUserDuringTrip(isRiding:wasRiding:recenterRequested:followsUser:userIsInteracting:)`: starting a trip enables follow, an active pan/pinch gesture turns it off (detected by walking MapKit's recognizer tree in `regionWillChangeAnimated`), and Recenter turns it back on. While riding, the camera calls `follow(displayedUserCoordinate)` (6 m / 2.5 s throttle, preserving zoom/pitch/heading via `MapCameraHelper.camera(from:centeredAt:)`). `recenterOnUser()` works on the retained position without requesting background work. |
| Followed vehicle looked like every other vehicle | `VehicleAnnotationView` only swapped a border to green; no follow badge or label existed and there was no shared policy deciding which vehicle is “followed”. | `VehicleAnnotationView` now adds a green `highlightRing`, a green `followBadge` with a white location icon and a green route label with white text, plus accessible labels “Followed vehicle L1” vs “Vehicle L1”; `UserLocationPresentation.followedVehicleID` limits this to the focused vehicle only while riding and is used by both `viewFor` and `refreshVehicleHighlight`. |
| Marker layering vs. labels | The rider view used `zPriority = .max`, which could draw it above stop labels; labels had default priority. | The person annotation uses `.defaultUnselected` while `StopLabelView` uses `.defaultSelected`, keeping the avatar above route overlays/accuracy circle and below stop labels. Annotations are naturally above overlays in MapKit. |
| New marker/searching copy needed localization and test coverage | New UI strings were English-only and no marker-specific tests/UI checks existed. | Added 8 Italian translations (catalog now 290 keys): “Your location”, searching/riding variants, “Recenter on my location”, “Searching for location…”, “Vehicle %@”, “Followed vehicle %@”. |

### Tests and evidence

- `Tests/UserLocationMarkerTests.swift` (new, 9 XCTest):
  `testRetainedPositionIsUsedOnlyWhileTheFixIsBrieflyMissing` and
  `testAppModelRetainsLastKnownPositionAndRecenterToken` cover live/retained
  fallback, searching state, remembered coordinate and Recenter token on a
  preview `AppModel`; `testAccuracyRadiusIsShownOnlyForUsefulFixes` and
  `testHeadingConeUsesOnlyValidCourses` cover nil/zero/negative/NaN/wide
  accuracy and invalid course values;
  `testOnlyTheFollowedVehicleGetsTheDistinctMarker` and
  `testCameraFollowsUserDuringTripAndRecenterRestoresAfterPan` cover
  `MapFollowPolicy` edges (start trip, pan, stay off, Recenter, trip end);
  `testPersonMarkerIsNeverHiddenWhileRidingAndSupportsHeadingAndSearching`
  and `testRecenterButtonAndSearchingBannerAreWired` guard the root-cause
  lines (`isHidden = model.isRiding`, `view.isHidden = personRiding` and
  `personView?.isHidden = model.isRiding` must not exist), accuracy circle,
  z-order and wiring; `testNewMarkerCopyIsLocalizedInItalian` checks all 8
  keys.
- `UITests/Round8UITests.swift` gained
  `testUserMarkerStaysVisibleBeforeDuringAndAfterSimulatedTrip`: launches at
  Dante with `DEMO_UI_STATUS=1`, asserts `map-debug-status` reports
  `marker=visible` and `follow=off` and the accessible `map-user-marker`
  exists as “Your location”; starts a demo transit trip; asserts the marker is
  still present, labelled “Your location, following trip”, status reports
  `marker=visible follow=user`; taps `map-recenter-user` and rechecks follow;
  ends the trip with confirmation and asserts the marker persists with
  `marker=visible follow=off` and label back to “Your location”. It passed
  standalone in 21.0 s and in the full suite in 19.0 s. Attachments:
  `user-marker-before-trip`, `user-marker-during-trip`,
  `user-marker-after-trip`.
- Debug status string now includes `marker=none|pending|hidden|searching|visible`
  and `follow=user|off` (used by the UI test and diagnostics; compiled in all
  builds, only displayed when `DEMO_UI_STATUS=1`).
- Counts after Step 5: **169 XCTest** (+9), **66 Swift Testing in 12 suites**
  (unchanged), **13 XCUITests** (+1). Zero compiler warnings in app, test, UI
  test, widget or watch sources; only the pre-existing widget/watch
  `appintentsmetadataprocessor` metadata-skip message remains.

### Verification — Step 5 (real command output)

`bash /tmp/r8-verify.sh step5` ran `xcodegen generate`, `./scripts/lint.sh`,
the full `HowToGo` test action (unit + UI tests) and both extension builds:

```text
== xcodegen ==
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/emad/Desktop/NapoliMappa/HowToGo.xcodeproj
== lint ==
lint exit=0
== test ==
	 Executed 169 tests, with 0 failures (0 unexpected) in 4.878 (4.920) seconds
✔ Test run with 66 tests in 12 suites passed after 1.241 seconds.
	 Executed 13 tests, with 0 failures (0 unexpected) in 187.895 (187.907) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-19 01:38:24.238 appintentsmetadataprocessor[63987:2532959] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-19 01:38:36.101 appintentsmetadataprocessor[64366:2534729] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step5 lint=0 test=0 widget=0 watch=0
```

Focused UI rerun before the full suite:

```text
Test Case '-[HowToGoUITests.Round8UITests testUserMarkerStaysVisibleBeforeDuringAndAfterSimulatedTrip]' passed (21.015 seconds).
	 Executed 1 test, with 0 failures (0 unexpected) in 21.015 (21.017) seconds
** TEST SUCCEEDED **
```

### HIG + SwiftUI review (Step 5 changed files)

- `Sources/Map/UserLocationPresentation.swift` (new): pure, documented
  `UserLocationPresentation` and `MapFollowPolicy` — no UIKit/MapKit imports in
  the decisions; one place owns retention, searching, accuracy radius, course
  validation and followed-vehicle selection. No findings.
- `Sources/Map/TransitMapView.swift`: removed both hiding paths, added
  searching/accuracy/heading/follow wiring, pan-to-stop follow and label
  z-order; `MapFollowPolicy` keeps the camera logic testable. The accuracy
  circle is inserted below route overlays so it never paints over lines. No
  outstanding findings.
- `Sources/Map/PersonAnnotationView.swift`: riding is a style (green ring +
  scale), never `isHidden`; searching badge and cone layer are additive and
  accessible labels update in all states. No findings.
- `Sources/Map/VehicleAnnotationView.swift`: followed vehicle now has a ring,
  label and badge distinct from the rider's marker; accessible label names it.
  No findings.
- `Sources/App/MapScreen.swift` / `Sources/Features/AppModel.swift`: location
  is retained on the model rather than in the map view; the searching pill
  appears only while a retained position stands in for a missing fix; Recenter
  uses the displayed coordinate. No findings.
- `UITests/Round8UITests.swift`: new UI test checks accessibility presence and
  labels before, during and after a simulated trip, plus real Recenter tap.

### Unverified / limitations (Step 5 scope)

- No physical iPhone or real GPS: heading cone rotation, live accuracy circle
  size/opacity and real walking camera follow were verified by pure policy
  tests, source wiring checks and a simulator debug-status/marker UI test; a
  real Core Location course and moving GPS trace were not observed on device.
- The “briefly missing fix” searching state is produced by setting
  `userCoordinate` to `nil` in the unit test and by the model's retention
  logic; the simulator/UI test did not make Core Location naturally drop a fix
  for a few seconds, so the searching pill/badge was verified in unit tests
  rather than a live UI run.
- Pan-to-disable-follow relies on MapKit's internal gesture recognizers being
  active during `regionWillChangeAnimated`; this path is covered by pure
  `MapFollowPolicy` tests and source wiring but was not automatically panned
  in the UI test.
