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
| 5 | `6c78222` | Keep the user marker visible and follow the rider | 169 XCTest + 66 Swift Testing (12 suites) + 13 XCUITests |
| 6 | `85e3be6` | Validate transit data, fix wrong routes and import complete Line 2 | 178 XCTest + 66 Swift Testing (12 suites) + 13 XCUITests |
| 7 | this commit | Real walking access, long-walk honesty and dotted MapKit fallback | 187 XCTest + 67 Swift Testing (12 suites) + 14 XCUITests |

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
| 6 | **apple-design (HIG)** — honest data and geometry: never draw a wrong branch as the line, label approximate geometry as approximate, keep real out-of-box destinations; **swiftui-expert** — one decoded source of truth shared by direction and segment geometry, with pure/testable representative selection. | **HIG:** the map no longer draws a rare branch/loop as the main line for 181/175/196/201BR; all 10 EAV rail lines have a drawn shape (previously a fallback stop polyline) and these 20 rebuilt shapes are explicitly marked `approximate_shapes` and densified to ≤150 m segments rather than presented as street-accurate; Line 2 now shows and contains all 12 stations in both directions and the station layer; 22,349 empty/route-name headsigns now name the real terminal, while 7 genuine out-of-box destinations (Sorrento, Aversa, Baiano…) are kept and listed. **SwiftUI/model:** `TransitStore` decodes optional `direction_representatives` and `approximate_shapes` (old bundles still load with longest-trip fallback), and `buildDirections`/`segmentShape` share one `representativeTripsByDirection` lookup so the drawn line and ride slice can never disagree again; no UI or localization changes were needed this step. No outstanding Step 6 findings; field/ground-truth verification remains unverified. |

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
| 7 | **apple-design (HIG)** — real walking is part of the trip: show actual walk minutes, target and steps, and label a failed MapKit lookup as approximate instead of hiding it or drawing a silent straight line; **swiftui-expert** — pure testable access-stop/walk-only policies, with walk-only kept out of transit ranking. | **HIG:** route rows state honest walk minutes; a first walk over 15 min keeps its transit options and shows a “Long walk” badge next to one appended “Walk only” option; itinerary walk legs read “Walk N min to <stop/destination>” and list MapKit turn-by-turn steps with SF Symbols and distances when a real street route resolves; a real walk is a teal dashed line and a failed lookup is a gray dotted two-point line with an orange “Approximate walking route” subtitle and no invented steps; while resolving, the subtitle says “Finding walking route…”, never a straight-line estimate; the nearest five boarding stops within ~1 km always consider a metro/rail/funicular station inside reach (demo origin: 477 m to PISACANE, 784 m to DUOMO L1). **SwiftUI/model:** `AccessStopPolicy` is a pure policy replacing the old radius/limit constants (`maxWalkDistance=1000`, `maxStops=5`, station modes metro/rail/funicular) and is used for both origin and destination access; `WalkOnlyAlternative` is excluded from scoring, Fastest/Suggested badges and ranking and cannot start trip navigation (no ride leg); `WalkingRouter` retries MapKit once (default `[0.4]` s) then always returns a drawable two-point approximate fallback, removing the distance cap and water geocoder; `TransitJourney.updatingWalking` applies both real and approximate geometry so a walk leg is never dropped; all eight new strings are localized in English and Italian, and the badge uses `LocalizedStringKey` with `.textCase(.uppercase)`. No outstanding Step 7 findings. |

## Step 6 — Transit data validator, route fixes and complete Line 2

Rule applied: **apple-design (HIG)** — honest data and geometry: never draw a
wrong branch as the main line, label approximate geometry as approximate, keep
real out-of-box destinations; **swiftui-expert** — one decoded source of truth
shared by direction and segment geometry, with pure/testable representative
selection.

The user prompt placeholder for the specific wrongly drawn lines was not filled
in. No particular line is claimed from that report; the validator was written to
discover defect classes from the data, and the table below lists only issues
proved by the bundle and fixture/GTFS evidence.

### Root causes and fixes

| Problem | Root cause | Fix |
| --- | --- | --- |
| Wrong branch drawn as a direction's main line | `TransitStore.buildDirections` and `segmentShape` each picked `candidates.max(by: stops.count)`. On 181 dir 0, 175 dir 0, 196 dir 0 and 201BR dir 1 the longest trip is a minority branch (43/57/37/13 stops, 2/6/35/14 runs) instead of the dominant pattern (29/40/36/10 stops, 137/82/112/20 runs). | Added `direction_representatives` to `Resources/route_overrides.json` (curated per-line policy `dominant_pattern`) and emitted by `scripts/apply_route_overrides.py`. `TransitStore` decodes `direction_representatives` (optional, old bundles fall back to longest) and stores one `representativeTripsByDirection` lookup shared by `buildDirections` and `segmentShape`. Validator `direction_rare_variant_representative` checks chosen runs ≥ dominant runs unless policy is `full_station_coverage`. |
| 20 displayed rail directions had no shape | All trips of the 10 EAV rail routes (bundle routes 111–120: lines 1, 1., 2, 4, 5, 5., 6, 8, 9, 9.) had `shape_index = -1`, so the map drew a fallback stop polyline; route 111 also had two >5 km jumps. | `rebuild_missing_shapes` builds each direction from its most complete stop pattern, densified at ≤150 m segments (20 shapes, indices 255–274, 10–134 points, longest segment 150.4 m), marks them in `approximate_shapes`, and assigns every trip of the direction. They are explicitly approximate straight stop-to-stop connectors, not street geometry. |
| Line 2 missing 3 stations | Only 9-stop L2 trips fell inside the profiled service dates; Pozzuoli Solfatara, Bagnoli Agnano Terme and Cavalleggeri Aosta were absent from both directions and the station layer (155 stations). | `station_completeness` imports the 12-stop Trenitalia trips from `GTFS/trenitalia` (3 stops, 121 trips = 62 dir 0 + 59 dir 1, 2 raw 14-point shapes). Their service calendar is outside the profile dates so their mask is 0; they drive full-line geometry and station membership (station layer now 158), while departures still use the existing mask-7 trips. `121-1` uses policy `full_station_coverage` (59 runs vs 62 for the 9-stop pattern) and is reported as an explicit validator `info`, not hidden. L2 headsigns are now `POZZUOLI SOLFATARA` / `NAPOLI S.GIOVANNI BARRA`. |
| 887 stop entries had no shape snap (`shape_index = -1`) | The builder snaps stops only to the nearest shape vertex within 500 m; sparse official shapes can leave a stop metres from the drawn polyline but >500 m from every vertex (10 route-dirs: 22 N6 dir0, 27 N5 dir1, 53 612 dir1, 54 633 dir1, 66 R5 dir1, 68 S3A dir0, 85 421 dir1, 86 412 dir1, 89 180 dir1, 92 169 dir1). | `resnap_unassigned_stops` (override `resnap_unassigned_stops`, max 1000 m) assigns only missing entries to the nearest existing vertex inside their already-assigned monotonic neighbours. All 887 resolved, 0 remaining, no trip has a backward snap; representative stops are 0 >150 m from the drawn polyline. |
| Duplicate stop records | Three same-name records landed in the same 4-decimal coordinate cell (ANM:4959/4942 COZZOLINO, ANM:6224/6220 S. GIOACCHINO, ANM:6351/6347 GARIBALDI). | `duplicate_stop_merges` remaps all trip references to the canonical stop and removes the alias; the fixer rejects any merge that would make a trip repeat a stop. |
| 221 trips had empty or route-name headsigns | Raw ANM/EAV trips often carried no headsign, so direction labels fell back or read like the route name. | `normalize_headsigns` sets every such trip to its terminal bundled stop (22,349 trips normalized; headsign table 29 → 172 strings). Seven EAV trips whose real destination lies beyond the map box keep their true headsign (Sorrento, Torre Annunziata - Oplonti, Aversa, Poggiomarino ×2, Sarno, Baiano); they are allowlisted in `headsign_normalization.out_of_bbox_headsigns` and reported as `out_of_bbox_headsign` info. |
| No independent data-quality check existed | Data assumptions lived only in ad-hoc diagnostics; nothing checked the committed bundle against the app's runtime geometry rules. | Added `scripts/validate_transit_data.py` (text report and `--json`, exit 1 on errors, `--strict` on warnings) mirroring `TransitStore.buildDirections` / `shapeSlice` and `StationLayout.stations`. Every finding prints route, direction, issue, fix and data. Rules and thresholds are documented in `docs/DATA-QUALITY.md`. |

### Before / after validation numbers

`python3 scripts/validate_transit_data.py` (pre-fix bundle at `6c78222` vs fixed):

| Metric | Before | After |
| --- | ---: | ---: |
| Stops / routes / directions | 2,437 / 122 / 241 | 2,437 / 122 / 241 |
| Trips (inactive mask 0) | 22,921 (0) | 23,042 (121) |
| Shapes / approximate shapes | 253 / 0 | 275 / 20 |
| Rail stations in station layer | 155 | 158 |
| Headsign strings | 29 | 172 |
| Directions using fallback polyline | 20 | 0 |
| **Errors** | **261** | **0** |
| **Warnings** | **177** | **38** |
| Info (documented exceptions) | 17 | 18 |

Pre-fix errors: `direction_fallback_geometry` 20, `shape_teleport` 2,
`duplicate_stop_record` 3, `missing_headsign` 221,
`rail_route_missing_station` 3, `direction_rare_variant_representative` 4,
`too_few_shape_points` 8. Remaining warnings: `sparse_shape_segment` 29 and
`variant_stop_off_corridor` 9; info: `short_shuttle_shape` 10,
`out_of_bbox_headsign` 7, `direction_representative_full_coverage` 1. All are
documented in `docs/DATA-QUALITY.md` (official sparse GTFS shapes left as-is,
minority branch variants, legitimate elevator shuttles on routes 95–99, real
out-of-box EAV destinations, and the L2 full-coverage representative).

The real `Resources/napoli_transit.json` was updated only by
`python3 scripts/apply_route_overrides.py` (never hand-edited; hash matches the
fixed test copy, and a second run is byte-identical with zero changes). The fixer
is also called at the end of `scripts/build_transit_data.py`.

### Tests and evidence

- `scripts/validate_transit_data.py` (new): 17 validation rules with route,
  direction, issue, fix, data; text and `--json` output. Full report summary:

```text
Summary
  errors=0 warnings=38 info=18
  info    direction_representative_full_coverage: 1
  info    out_of_bbox_headsign: 7
  info    short_shuttle_shape: 10
  warning sparse_shape_segment: 29
  warning variant_stop_off_corridor: 9
  directions_with_rare_representative=1

RESULT: PASS (0 errors, 38 warnings)
```

- `scripts/apply_route_overrides.py` + `Resources/route_overrides.json` (new):
  rerunnable/idempotent fixer. Real run output:

```text
→ merged duplicate stops: 3
→ station completeness added: 3 stops, 121 trips, 2 shapes
→ normalized headsigns: 22349 trips
→ direction representatives: {'23-0': '390_CodUdp:D616_32029612', '50-0': '390_CodUdp:D616_32029932', '51-0': '390_CodUdp:D616_32024011', '56-1': '390_CodUdp:D616_32025113', '121-1': 'IT::VehicleJourney:railTRENITALIA:80083_0_8-20891-E3E-0083_8-20891-E3E-0083'}
→ re-snapped missing stop shape indices: 887 (unresolved 0)
→ rebuilt approximate shapes: 20 (marked 20 total approximate)
→ 2437 stops, 122 routes, 23042 trips, 275 shapes, 172 headsigns
→ wrote /Users/emad/Desktop/NapoliMappa/Resources/napoli_transit.json
```

- `scripts/test_validate_transit_data.py` (new, 18 Python unittest cases):
  expected real-bundle stats, per-line representatives, L2 stations in both
  directions and station layer, EAV approximate shape density, zero missing /
  backward snaps, headsign rules, mutation tests that re-introduce rare-variant,
  wrong-headsign, missing-snap/trip-shape and missing-station errors, CLI exit
  codes and JSON, fixer idempotency + merge/resnap/normalization units:

```text
$ python3 -m unittest scripts/test_validate_transit_data.py
----------------------------------------------------------------------
Ran 18 tests in 14.563s

OK
```

- `Tests/TransitDataQualityTests.swift` (new, 9 XCTest cases against the real
  bundled `TransitStore`): merged aliases removed and canonical records kept;
  every trip references valid unique stops with monotonic in-range shape snaps
  and non-negative shape; no empty/route-name headsign anywhere; the four
  curated representatives match expected stop counts/headsigns and
  `segmentShape` equals the displayed direction shape for each; L2 has all 12
  stations in both directions and in `StationIndex.stations`; all 20
  approximate EAV shapes have ≥10 points and ≤160 m segments; trips using
  approximate shapes stay monotonic inside their shape.
- `docs/DATA-QUALITY.md` (new): checker rules/thresholds, before/after numbers,
  per-line fixes, residual exceptions and unfixable/future items.
- `TransitStore.swift` now decodes optional `direction_representatives` and
  `approximate_shapes`; all existing bundle/route/L2 tests continue to pass.
- Counts after Step 6: **178 XCTest** (+9), **66 Swift Testing in 12 suites**
  (unchanged), **13 XCUITests** (unchanged, no UI changes). Zero compiler
  warnings in app, test, UI test, widget or watch sources.

### Verification — Step 6 (real command output)

`bash /tmp/r8-verify.sh step6`:

```text
== xcodegen ==
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/emad/Desktop/NapoliMappa/HowToGo.xcodeproj
== lint ==
lint exit=0
== test ==
	 Executed 178 tests, with 0 failures (0 unexpected) in 7.058 (7.109) seconds
	 Executed 178 tests, with 0 failures (0 unexpected) in 7.058 (7.110) seconds
✔ Test run with 66 tests in 12 suites passed after 1.613 seconds.
	 Executed 13 tests, with 0 failures (0 unexpected) in 196.383 (196.401) seconds
	 Executed 13 tests, with 0 failures (0 unexpected) in 196.383 (196.402) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-19 02:12:22.505 appintentsmetadataprocessor[67933:2595677] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-19 02:12:34.489 appintentsmetadataprocessor[68273:2597403] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step6 lint=0 test=0 widget=0 watch=0
```

### HIG + SwiftUI review (Step 6 changed files)

- `scripts/validate_transit_data.py`, `scripts/test_validate_transit_data.py`:
  independent audit mirroring Swift runtime semantics; reports every route,
  direction, issue and fix instead of hiding exceptions. No UI impact.
- `Resources/route_overrides.json`, `scripts/apply_route_overrides.py`,
  `scripts/build_transit_data.py`: curated, deterministic, idempotent
  preprocessing; approximate shapes are explicitly marked, not disguised as
  real geometry. No outstanding findings.
- `Resources/napoli_transit.json`: regenerated via the fixer; Line 2 station
  layer is complete, branch variants no longer drawn as main lines, EAV rail
  lines have drawn shapes, headsigns name real terminals. No hand edits.
- `Sources/Data/Transit/TransitStore.swift`: optional decoding keeps old
  bundles loadable; one `representativeTripsByDirection` table feeds both the
  direction polyline and segment slice, removing the duplicated longest-trip
  selection. No SwiftUI view or localization changes were required this step.

### Unverified / limitations (Step 6 scope)

- Geometry correctness was verified against the GTFS feeds and an independent
  checker, not against field GPS traces or ground-truth street geometry.
- The 20 rebuilt EAV rail shapes are approximate straight stop-to-stop lines
  (densified ≤150 m); they are not street-accurate and are labelled approximate.
- The 887 re-snapped stop entries snap to the nearest existing official shape
  vertex, which can be up to ~638 m from the stop along a sparse segment; they
  are on the drawn polyline but are vertex snaps, not projection splits.
- 29 official sparse shape segments >1 km (including the 14-point Trenitalia L2
  shape, up to 3,529 m) are advisory warnings and were left as published.
- 9 minority branch variants have stops off the displayed dominant-pattern
  shape (R7, 181, 460, 254, 175, 201BR, 654, 204); representative stops are
  within 150 m.
- 7 real EAV headsigns name destinations beyond the map box; 10 lift/elevator
  shuttle directions legitimately have 2–3 point shapes.
- L2 full 12-stop trips have mask 0 (outside the profiled calendar) and are
  used for geometry/stations only; active departures still use the 9-stop trips.
- The user's specific reported wrong-line list was not provided, so no claim
  is made that those exact reported lines were reproduced.

## Step 7 — Real walking legs, long walks and MapKit fallback

Rule applied: **apple-design (HIG)** — real walking is part of the trip: show
actual walk minutes, target and steps, and label a failed MapKit lookup as
approximate instead of hiding it or drawing a silent straight line;
**swiftui-expert** — pure testable access-stop/walk-only policies, with
walk-only kept out of transit ranking.

### Root causes and fixes

| Problem | Root cause | Fix |
| --- | --- | --- |
| Access stops ignored nearby stations | The planner only took the single nearest radius/limit set (`maxAccessDistance = 1_200`, `maxAccessStops = 64`); five nearest surface stops could all be ordinary bus stops and hide a metro/rail entrance a little farther away. | New `AccessStopPolicy` (`maxWalkDistance = 1_000`, `maxStops = 5`, `stationModes = [.metro, .rail, .funicular]`) takes the five nearest stops within ~1 km and, when none is a station but a station exists within the radius, replaces the farthest surface pick with the nearest station and re-sorts. Used for both origin and destination access; plan retries at 2.5 km then unlimited rather than returning “no transit”. |
| Walking felt detached from the stop/destination and hid street detail | Walk leg titles were generic and the itinerary showed only minutes; MapKit `WalkingRoute.steps` were carried by the router but not rendered in the itinerary. | Access/egress walk legs now carry `walkTargetName` (boarding stop or destination name) and `walkSteps`; the itinerary headline is “Walk N min to <stop/destination>” (transfer waits keep “Transfer at/Change at”), followed by the resolved distance/route kind and real MapKit steps with direction symbols and distances. Demo origin `DEMO_ORIGIN=40.8410,14.2650` is 477 m from PISACANE and 784 m from DUOMO L1. |
| >15 min access walk had no honest label or direct alternative | Only transit journeys were produced; a long opening walk was presented like any other option or could be filtered out. | `WalkingComfort.longWalkMinutes = 15`; when any transit option has a first walk over 15 min, the planner appends one `WalkOnlyAlternative` (single walk leg to the destination, id `walk-only-<destination>`, total = walk minutes). Ranked transit order and identities are unchanged; the walk-only option never scores, is never Fastest/Suggested, is listed last, and `LiveCapability.supportsTripActivity` keeps it from starting trip navigation. Route rows hide line badges/wait text and show “Walk only”; long-walk transit rows show a “Long walk” badge. |
| MapKit failure dropped a walk leg or used a hidden two-attempt policy | Failed lookups longer than 600 m or crossing water returned `WalkingRoute.none()`, so the leg disappeared from the overlay and itinerary. | `WalkingRouter` retries once (`retryDelays = [0.4]` → 2 attempts), then always returns a drawable two-point `WalkingRoute.approximate` (straight dotted line, 80 m/min estimate, no steps). Distance cap, water checker/geocoder and `maxApproximateDistance` are removed. `isDrawable` accepts any ≥2-point real route or exactly two distinct approximate endpoints. `TransitJourney.updatingWalking` applies both real and approximate routes; the overlay draws approximate routes dotted gray and real routes dashed teal; approximate subtitles are orange “Approximate walking route”. |
| Leg titles/totals disagreed after refinement | Totals, Live Activity and navigation read estimates while the itinerary drew refined walk legs. | `replacingWalk(with:)` updates both real and approximate geometry and `walkSteps` only for real routes; `walkMinutes`, `totalMinutes`, arrival, `TripActivityBuilder.walkMinutesBefore` and navigation hints all read the refined leg. |

### Tests and evidence

- `Tests/WalkingLegsTests.swift` (new, 8 XCTest): demo origin is 400–800 m
  from its nearest stop (477 m, PISACANE); `AccessStopPolicy` picks the nearest
  five within 1 km, replaces the farthest surface pick with DUOMO (L1 metro)
  and keeps four surface stops; station modes are metro/rail/funicular;
  a far-origin journey to PIAZZA GARIBALDI starts and ends with walk legs whose
  minutes add up to `walkMinutes`/`totalMinutes`; applying a 3-point MapKit
  access walk with steps replaces the estimate and flows into totals, the
  Live Activity and a dashed overlay segment; door-to-door ranking prefers the
  shorter walk at equal ride arrival; long-walk planning from a fixture origin
  (>15 min to nearest stop) keeps all transit options, flags them, appends
  exactly one `Walk only` alternative last, and the near-origin case adds none;
  headline copy for access, egress, transfer and arrived legs; walk-only
  headline.
- `Tests/WalkingRouterTests.swift` (14 XCTest, rewritten for Step 7): real
  MapKit route after one failed attempt (2 calls) is cached and carries
  steps; failure returns the drawable two-point approximate fallback after
  exactly 2 calls and is not cached; default router retries once; long failed
  lookup is still a two-point fallback with 80 m/min minutes; implausible
  result is rejected and falls back; real route refinement updates walk leg,
  total, Live Activity walk minutes and stale date; approximate fallback is
  applied too, flagged `isApproximateWalk`, with empty `walkSteps`; dash
  patterns differ for real and approximate and are never solid.
- `Tests/JourneyOverlayTests.swift`: unrefined journeys draw no walk segment;
  both short and long approximate fallbacks are drawn as one dotted walk
  segment (`0-access`) with two coordinates.
- `Tests/LocalizationTests.swift` (+1 Swift Testing): eight new keys translated
  in Italian (`Long walk` → `Lunga camminata`, `Walk only` → `Solo a piedi`,
  `Suggested` → `Consigliato`, `Finding walking route…`, `Walking route
  unavailable`, `Approximate walking route`, `Street route`, `%@ walk`), plus
  the existing “Walk %lld min to %@” formats `7, PISACANE` →
  “Cammina 7 min fino a PISACANE”. Catalog has 298 keys (+8, +80 lines only;
  original key order preserved).
- `UITests/Round8UITests.swift` (+1 XCUITest):
  `testDemoOriginFarFromStopsShowsWalkLegWithMinutesAndStationName` launches
  with `DEMO_ORIGIN=40.8410,14.2650`, `DEMO_TIME=12:00`,
  `DEMO_DIRECTIONS=Garibaldi`, `DEMO_UI_STATUS=1` and simulated location at the
  demo origin; it asserts the debug status user coordinate is the demo origin,
  ≥2 route options load, the itinerary shows a static text beginning
  “Walk ” and containing “ min to ”, with minutes ≥4. Passed in 8.600 s and
  attached a `far-origin-walk-leg` screenshot.
- Counts after Step 7: **187 XCTest** (+9: +8 `WalkingLegsTests`, +1 net in
  rewritten `WalkingRouterTests`), **67 Swift Testing in 12 suites** (+1), **14
  XCUITests** (+1). Zero compiler warnings in app/test/UI test sources; widget
  and watch builds keep only the pre-existing `appintentsmetadataprocessor`
  metadata-skipped warning.

### HIG + SwiftUI review (Step 7 changed files)

- `Sources/Models/DirectionsModels.swift`: walk legs carry the real target and
  steps; real and approximate walks are both applied so a leg cannot vanish;
  `isLongWalk`/`isWalkOnly` are honest computed states; dash pattern is
  explicit per route kind. No outstanding findings.
- `Sources/Features/WalkingRouter.swift`: one retry then a clearly approximate
  dotted fallback with no invented steps; approximate routes are not cached.
  Removed water/distance heuristics that silently dropped legs. No outstanding
  findings.
- `Sources/Features/RoutePlanner.swift`, `RaptorPlanner.swift`,
  `JourneyOverlayBuilder.swift`: pure `AccessStopPolicy`, station-aware nearest
  five, target names on every walk leg, `WalkOnlyAlternative` appended outside
  transit ranking/scoring, approximate walks included in overlays. No
  outstanding findings.
- `Sources/Features/TransitJourneyRow.swift`, `Resources/Localizable.xcstrings`:
  “Long walk”/“Walk only” badges, honest walk-only row (no line badges or wait
  text), “Walk N min to <target>” headlines, distance/route-kind subtitle with
  orange approximate wording, step-by-step rows (symbol, instruction,
  distance), combined accessibility labels, localized badges via
  `LocalizedStringKey` and `.textCase(.uppercase)`, en/it keys. No outstanding
  findings.
- `Sources/Map/TransitMapView.swift`: walking overlays use dashed teal for real
  street geometry and dotted gray for approximate connectors. No outstanding
  findings.

### Verification — Step 7 (real command output)

`bash /tmp/r8-verify.sh step7`:

```text
== xcodegen ==
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/emad/Desktop/NapoliMappa/HowToGo.xcodeproj
== lint ==
lint exit=0
== test ==
	 Executed 187 tests, with 0 failures (0 unexpected) in 6.673 (6.719) seconds
✔ Test run with 67 tests in 12 suites passed after 1.158 seconds.
	 Executed 14 tests, with 0 failures (0 unexpected) in 195.775 (195.788) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-19 11:32:11.034 appintentsmetadataprocessor[73070:2672131] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-19 11:32:22.688 appintentsmetadataprocessor[73453:2673866] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step7 lint=0 test=0 widget=0 watch=0
```

The final summary line printed by the runner is
`SUMMARY step=step7 lint=0 test=0 widget=0 watch=0`. After the verification
run the localization catalog was restored to original key order (same eight
new keys; `LocalizationTests` re-run: `✔ Test run with 5 tests in 1 suite
passed after 0.004 seconds.`, `** TEST SUCCEEDED **`).

### Unverified / limitations (Step 7 scope)

- Simulator-only verification: real MapKit `MKDirections` street steps and
  durations were exercised on the iOS 27 simulator (with stubbed provider tests
  for retry/fallback); no physical-device walk or real street ground truth was
  recorded.
- `DEMO_ORIGIN=40.8410,14.2650` is an opt-in reproducible 400–800 m origin for
  tests/demos; the default `SKIP_LOCATION` coordinate (Piazza Dante, ~93 m from
  the nearest stop) is unchanged so existing UI tests keep their assumptions.
- The dotted approximate fallback is intentionally a straight two-point line
  estimated at 80 m/min (walking speed assumption); it is labelled approximate
  and carries no turn-by-turn steps.
- MapKit failure behaviour was verified with a stubbed provider (exactly two
  attempts, then fallback, not cached); no real MapKit outage was simulated on
  device.

## Step 8 — Shared widget payload, Next departures, Trip and Lock Screen widgets

### Applied skills
`widgets`, `apple-design`, `swiftui-expert` — all loaded before widget implementation. (All three required for this step.)

### Root causes and fixes

**Widgets scope:**
- **App Group not yet enabled in Apple Developer portal for all App IDs of team `CX3KTQP74T`.** The code uses `group.com.emad.howtogo` (`StorageKey.appGroupID` / `StorageGroup.appGroupID`). Container URL is logged at app launch (`HowToGoApp.init`) and widget process start (`HowToGoWidgets.init`) via `AppGroupSupport.logContainer`. When the shared `widget_payload_v1` is missing the provider logs an error and shows the "Open HowToGo once to set up" placeholder. This is the intended setup state — no crash, no blank widget.
- **Payload versioning.** A single versioned `WidgetPayload` (`version = 1`, stored under `widget_payload_v1`) holds `savedPlaces`, `lastKnownLocation`, `favouriteStop`, `nextDepartures`, `currentTrip`. `WidgetPayloadStore.load` rejects missing/corrupt/unknown-version data; `save` stamps `currentVersion`; `hasSameContent` ignores timestamps to avoid reload thrash.
- **Favourite stop selection.** The first saved place whose `stopID` resolves in `TransitStore` becomes the favourite. Next departures are computed app-side from the bundled timetable via `WidgetDeparturePlanner` (cap 3, sorted by departure, dedup line+headsign). No favourite stop → empty state. No active trip → `currentTrip = nil`.
- **App writes payload via `AppModel.publishWidgetPayload(force:)`** on launch (`force: true`), saved-place changes, significant location move/initial location, endTrip, and after every `refreshLiveActivity` (dedup unless changed). Each write calls `WidgetCenter.shared.reloadAllTimelines()`.
- **Widget kinds in one `@main HowToGoWidgets: WidgetBundle`:** `HowToGoWidget` (saved places small/medium), `HowToGoNextDepartures` (small/medium), `HowToGoTrip` (small only), `HowToGoLockScreen` (accessoryCircular/Rectangular/Inline), plus the existing `TripLiveActivityWidget()`. Bundle ID `com.EmadShakerTamrin.HowToGo.widgets`, extension point `com.apple.widgetkit-extension`.
- **Placeholders and snapshots.** `.placeholder` uses sample payload with `.redacted(reason: .placeholder)`. Setup state (`payload == nil`) shows "Open HowToGo once to set up". Gallery/preview and nil-payload snapshots return realistic sample content (never blank). Real `getSnapshot` uses real payload. Saved-places timeline uses MapKit snapshot with gradient fallback.
- **Deep links.** Small saved place → `howtogo://route?saved=<id>`; medium per-place `Link` + `howtogo://route` fallback; next departures → favourite stop saved link; trip/accessory → `howtogo://trip` (existing `TripActivityLink`). App `handleDeepLink` already supports saved place and `openFollowedTrip` (returns false on cold launch without state — existing behavior).
- **Italian strings.** Added to `Resources/Localizable.xcstrings`: `Current trip`, `%@ · %@` and 24 other widget keys. New `LocalizationTests.widgetStringsLocalised` covers 14 keys + format strings.
- **MapKit snapshot archiving fix.** `systemSmall` 360 pt @3x = 1080×1080 px (1,166,400 px²) exceeded WidgetKit's ~1,069,415 px² archiving limit. Changed `WidgetMapSnapshot` to render at 2× scale (720×720 and 1440×640) which stays under the limit while remaining sharp on the 164 pt small and 350 pt medium slots. The `showsBuildings = false` warning is expected on iOS 27 (deprecated); no functional impact.

### Tests and evidence

**Unit tests (`WidgetDataTests.swift` — 13 tests):**
- `testWidgetPayloadRoundTripsSavedPlacesDeparturesAndTrip` — encode/decode full payload
- `testWidgetPayloadSaveStampsTheCurrentSchemaVersion` — version stamping
- `testWidgetPayloadRejectsUnknownVersionsMissingAndCorruptData` — version gating
- `testWidgetPayloadEmptyHasNoPlacesDeparturesOrTripState` — empty payload
- `testWidgetPayloadSampleIsPopulatedForPlaceholdersAndSnapshots` — sample state
- `testWidgetPayloadContentComparisonIgnoresTimestampOnly` — reload dedup
- `testPublisherPicksTheFirstSavedStopAndListsUpcomingDepartures` — favourite stop + departures from bundled timetable
- `testPublisherWithoutASavedStopHasNoFavouriteOrDepartures` — empty state
- `testPublisherMapsAFollowedJourneyToTheTripWidgetState` — current trip mapping
- `testSavedPlacesAreReadableFromTheSharedStorage` — storage read
- `testLastKnownLocationUpdatesAndDetectsSignificantMoves` — location updates
- `testNearestSavedPlaceUsesTheLastKnownLocation` — nearest place selection
- `testTimelineRefreshStaysInsideTheRequestedWindow` — timeline policy

**Localization test:** `LocalizationTests.widgetStringsLocalised` — 14 keys + format strings.

**UI tests (`Round8UITests` — 6 tests, all passing):**
- `testDemoOriginFarFromStopsShowsWalkLegWithMinutesAndStationName`
- `testOpenPlaceCardReceivesSimulatedForegroundWalk`
- `testSettingsOpensPrivacyScreen`
- `testStartingATripShowsNavigationCardAndEndingAsksForConfirmation`
- `testTappingARouteOptionKeepsEveryOptionAndSelection`
- `testUserMarkerStaysVisibleBeforeDuringAndAfterSimulatedTrip`

**Runtime logs (simulator):**
- App Group container [app]: `/Users/emad/Library/Developer/CoreSimulator/Devices/D2500FA1-EF95-4868-9585-82FC12DAC0E3/data/Containers/Shared/AppGroup/E9C844CD-CFD0-49C9-B502-989925EFA40C`
- Widget process: `App Group container [widget]: …/Shared/AppGroup/E9C844CD-CFD0-49C9-B502-989925EFA40C`
- Payload published: `places=1/2 departures=1 trip=false` (demo seed)
- Shared plist contains `saved_places_v1` and 714-byte `widget_payload_v1` with Dante/Garibaldi saved places, favourite stop `ANM:6324` Dante, one L1 departure
- Widget timelines succeed: `HowToGoWidget:systemSmall`, `systemMedium`, `HowToGoNextDepartures:systemSmall`, `systemMedium`, `HowToGoTrip:systemSmall`, `HowToGoLockScreen:accessoryCircular/Rectangular/Inline` — all `Request ended … - success`

**Home Screen widget screenshots (light/dark):**
- `docs/shot-r8-home-light.png`, `docs/shot-r8-home-dark.png` — main page with small saved-places widget
- `docs/shot-r8-saved-medium-light.png`, `docs/shot-r8-saved-medium-dark.png` — medium saved-places widget
- `docs/shot-r8-next-departures-small-light.png`, `docs/shot-r8-next-departures-small-dark.png`
- `docs/shot-r8-next-departures-medium-light.png`, `docs/shot-r8-next-departures-medium-dark.png`
- `docs/shot-r8-trip-small-light.png`, `docs/shot-r8-trip-small-dark.png`
- `docs/shot-r8-lock-accessory-circular-light.png`, `docs/shot-r8-lock-accessory-circular-dark.png`
- `docs/shot-r8-lock-accessory-rectangular-light.png`, `docs/shot-r8-lock-accessory-rectangular-dark.png`
- `docs/shot-r8-lock-accessory-inline-light.png`, `docs/shot-r8-lock-accessory-inline-dark.png`
- Active-trip widget page: `docs/shot-r8-active-trip-page1.png`, `docs/shot-r8-active-trip-page2.png`, `docs/shot-r8-active-trip-page3.png`

All screenshots captured via `xcrun simctl ui booted appearance light|dark` + `xcrun simctl io booted screenshot` on iPhone 18 Pro simulator (iOS 27, device `D2500FA1-EF95-4868-9585-82FC12DAC0E3`).

### Verification — Step 8 (real command output)

`bash /tmp/r8-verify.sh step8`:

```text
== xcodegen ==
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/emad/Desktop/NapoliMappa/HowToGo.xcodeproj
== lint ==
lint exit=0
== test ==
	 Executed 196 tests, with 0 failures (0 unexpected) in 6.226 (6.266) seconds
	 Executed 196 tests, with 0 failures (0 unexpected) in 6.226 (6.267) seconds
✔ Test run with 68 tests in 12 suites passed after 0.911 seconds.
	 Executed 2 tests, with 0 failures (0 unexpected) in 24.381 (24.384) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 80.376 (80.380) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 90.337 (90.341) seconds
	 Executed 2 tests, with 0 failures (0 unexpected) in 39.005 (39.006) seconds
	 Executed 16 tests, with 0 failures (0 unexpected) in 234.098 (234.114) seconds
	 Executed 16 tests, with 0 failures (0 unexpected) in 234.098 (234.115) seconds
** TEST SUCCEEDED **
test exit=0
== app product version ==
0.2.0
2
false
== widget build ==
2026-12-19 15:22:04.810 appintentsmetadataprocessor[93937:2994934] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-19 15:22:18.897 appintentsmetadataprocessor[94324:2996796] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step8 lint=0 test=0 widget=0 watch=0
```

### HIG + SwiftUI review (Step 8 changed files)

- `Sources/Models/WidgetPayload.swift`: versioned `Codable` payload (`version = 1`), `WidgetPayloadStore` with version gating, content comparison ignoring timestamps, `.empty` and `.sample(now:)` factories. Pure, testable, no side effects.
- `Sources/Features/WidgetSync.swift`: `WidgetDeparturePlanner` (pure, synchronous favourite stop + departures from bundled timetable) and `WidgetPayloadPublisher` (builds payload from live state). No widget logic in the app.
- `Sources/Features/AppModel.swift`: `publishWidgetPayload(force:)` called on launch, saved-place changes, location moves, endTrip, Live Activity refresh — each write calls `WidgetCenter.shared.reloadAllTimelines()` when content actually changed.
- `WidgetExtension/WidgetSupport.swift`: single `HowToGoEntry` for all widgets, `WidgetEntryFactory` (placeholder/sample/snapshot/timeline), `HowToGoProvider` (TimelineProvider). Placeholders are synchronous; snapshots use real data when available, sample otherwise; timelines return setup state when payload missing.
- `WidgetExtension/HowToGoWidgets.swift`: `@main` bundle with 5 widgets (4 static + Live Activity). `contentMarginsDisabled()` for full-bleed map background.
- `WidgetExtension/HowToGoWidgetEntryView.swift` (saved places): small shows map + nearest/first place with deep link; medium shows up to 3 `Link` buttons per place. Gradient fallback when MapKit unavailable.
- `WidgetExtension/NextDeparturesWidget.swift`: favourite stop header + up to 2/3 departures with `WidgetLineBadge` (contrast-checked ink). Empty states for no favourite stop / no departures.
- `WidgetExtension/TripWidget.swift`: current trip small widget with line, instruction, progress, arrival countdown; idle when no trip.
- `WidgetExtension/LockScreenAccessoryWidget.swift`: accessoryCircular/Rectangular/Inline. Priority: trip → next departure → nearest saved place → app icon. SF Symbols, semantic text, single `.widgetAccentable()` group per Apple Design guidelines for tint/vibrant modes.
- `WidgetExtension/TripLiveActivityWidget.swift`: unchanged; remains in same bundle.
- `Resources/Localizable.xcstrings`: 26 new Italian keys for widgets/lock screen; format strings use positional specifiers.

All widget views use containerBackground, redacted placeholders, semantic colours, SF Symbols, no hard-coded colours, no forced light/dark. Lock Screen accessories follow Apple's guidance for circular/rectangular/inline families.

### Exact manual Apple Developer / App Store Connect steps (portal-side, not run)

1. Sign in to Apple Developer portal → Certificates, Identifiers & Profiles → Identifiers.
2. For each App ID of team `CX3KTQP74T` used by this project:
   - `com.EmadShakerTamrin.HowToGo` (app)
   - `com.EmadShakerTamrin.HowToGo.widgets` (widget extension)
   - `com.EmadShakerTamrin.HowToGo.watchkitapp` (watch)
   Enable **App Groups** capability and add `group.com.emad.howtogo`.
3. Regenerate all provisioning profiles (Development and Distribution) that include these App IDs so the App Group entitlement is embedded.
4. In Xcode, select the regenerated profiles for the app, widget, and watch targets (or let Automatic Signing pull them).
5. Build and run on device to confirm `containerURL(forSecurityApplicationGroupIdentifier: "group.com.emad.howtogo")` returns a valid URL in both app and widget processes.
6. In App Store Connect, create a new version, upload the build, and verify the App Group appears in the entitlements shown for the build.

These steps have **not been performed** in this round (no portal access). They are documented here for the release engineer.

### Unverified / limitations (Step 8 scope)

- **Apple Developer portal App Group enablement + regenerated profiles** — not performed; documented above as exact manual steps. Marked unverified.
- **Physical device verification** — simulator only. No real Lock Screen, Dynamic Island, interactive Live Activity, real GPS, real notification delivery, or field ground truth.
- **WidgetKit timeline reload behaviour under memory pressure / background app refresh cadence** — not stress-tested on device.
- **App Group plist write timing** — cfprefsd flush lag means the shared plist may not be immediately readable after `WidgetPayloadStore.save`; tests and manual verification terminate the app and wait before reading.
- **Lock Screen accessory widget rendering in always-on display / low-power mode** — not verified (simulator limitation).
- **Deep link cold-launch behaviour for `howtogo://trip`** — `openFollowedTrip` returns `false` without state (existing behaviour); not a regression.
- **Real-time departure data** — widget uses bundled timetable only; no live ANM feed in widget process.
- **Trip widget during multi-leg journeys with walking segments** — only the current ride leg is surfaced; walking legs not shown in widget.
