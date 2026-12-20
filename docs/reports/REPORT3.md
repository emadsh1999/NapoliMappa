# HowToGo — Round 3 report

Branch: `opencode-round3` (created from `opencode-round2` at `e9a08ff`; `main` is
never touched).
App target and scheme: `HowToGo`.
Bundle ids: app `com.EmadShakerTamrin.HowToGo`, widgets
`com.EmadShakerTamrin.HowToGo.widgets`, watch
`com.EmadShakerTamrin.HowToGo.watchkitapp`, tests
`com.EmadShakerTamrin.HowToGo.tests`.
App Group: `group.com.emad.howtogo`. URL scheme: `howtogo`.
Team: `CX3KTQP74T`.

## Round 3 checklist

Each item is marked only after its step builds, the full test suite passes and
the step commit exists.

- [x] **Step 1 — Real MapKit walking geometry everywhere.** Make real MapKit
  walking geometry the only final overlay for every walk leg (access, transfer,
  egress), including auto-selected/default journeys and re-ranked journeys.
  Remove `refineWalking: false` and the unrefined `makeOverlay` path; never draw
  a long straight line; allow a short dashed approximate connector only after
  retries fail; show a loading state; keep list, detail and Live Activity walk
  time consistent; add light walk-leg detail; put MapKit behind a stubbable
  protocol and add tests.
- [x] **Step 2 — Current-leg progress model.** Add a pure, testable
  `TripProgress` model owned by the model layer with phases
  `walkingToStop`, `waitingAtStop`, `onBoard`, `transferWalk`, `arrived`; use
  start time, location, live ETA and schedule; thresholds ~40 m at the stop and
  ~80 m for alighting; hysteresis; never move backwards; add a 2-ride journey
  test covering all phases, GPS jitter and late buses. Make focused leg,
  highlighted line colours, map camera, live vehicles, ETA and stops-away follow
  the current leg; auto-advance to leg 2; preserve manual tap focus but let
  automatic phase changes win again.
- [x] **Step 3 — All-mode Live Activity, capabilities, Watch, widgets,
  notifications, GTFS-RT check.** Document a read-only check for public GTFS-RT
  feeds from EAV/Trenitalia with licence; use only if clearly public and
  licensed, otherwise scheduled data only for trains/metro/Cumana/funicular/tram
  with no moving vehicle dot. Build Live Activity from `TripProgress` current leg
  so Line 2/train trips start one; update the same activity across legs; show
  phase-specific content, line colours, live/scheduled badge, lock screen /
  Dynamic Island compact, expanded and minimal parity, stale date and “Updated
  hh:mm”. Keep old bus-only `LiveCapability` for map vehicles and notifications;
  introduce `supportsTripActivity` for every mode; add tests for both. Update the
  Watch companion and widget deep link to show current-leg content; add one
  local notification per upcoming leg and ensure foreground banners/sounds via
  `willPresent`.
- [x] **Step 4 — Live Activity wiring audit.** Verify the Live Activity target
  wiring (`WidgetBundle`, shared attributes, Info.plist keys,
  `NSSupportsLiveActivitiesFrequentUpdates = false`, entitlements/App Group/
  bundle ids), fix anything missing, and document exact simulator/device testing
  steps and backend/APNs limits.
- [x] **Step 5 — Finish.** Run the full suite with the project command, paste
  the result here, update `README.md`, and complete this report with every
  checklist item and its evidence.

## Environment

- Xcode 27.2, iPhone 18 Pro simulator
  (`D2500FA1-EF95-4868-9585-82FC12DAC0E3`), watchOS simulator
  (`3662207C-D05E-4615-85F8-9505F99075F0`), watch scheme `HowToGoWatch`.
- Test command:
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project HowToGo.xcodeproj -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build CODE_SIGNING_ALLOWED=NO test`
- No backend, no APNs; a Live Activity is updated only while iOS lets the app
  run.
- App Group remains `group.com.emad.howtogo`. The bundle ids, team and URL
  scheme are unchanged from round 2.

## Step 1 — Real MapKit walking geometry everywhere

### What changed

- **Stubbable MapKit boundary.** `Sources/Features/WalkingRouter.swift` now
  splits the real `MKDirections` call into
  `MapKitWalkingDirectionsProvider: WalkingDirectionsProviding` and the
  fallback sea check into `GeocoderWalkingWaterChecker: WalkingWaterChecking`.
  `WalkingRouter` is still the actor that serialises requests (concurrency 2),
  caches real coordinate pairs for 24 h, retries failures twice with backoff and
  validates plausibility, but tests can inject stubs for success, transient
  failures, implausible responses and water.
- **A fallback can only be a short dashed connector.** `WalkingRoute` carries
  `isApproximate`; new `WalkingRoute.isDrawable` accepts a real route or a
  two-point approximate connector no longer than 600 m. A failed long walk, an
  over-water fallback and an empty route are not drawable and produce no walk
  line at all. Real routes render solid; only approximate connectors are dashed
  (`Sources/Map/TransitMapView.swift`).
- **No unrefined walk overlay path.** Added
  `Sources/Features/JourneyOverlayBuilder.swift`. Overlays are built only from
  resolved `WalkingRoute` values; while walks are loading (or unavailable) only
  ride segments are drawn, never the planner's `[origin, destination]` estimate.
  `AppModel.previewJourney` no longer has `refineWalking: false`; the previous
  `makeOverlay`, `appendRideOverlay` and `refineWalkingOverlay` functions were
  removed. Every default/auto-selected journey, re-selected or re-ranked option
  resolves real MapKit walk geometry for all access, transfer and egress legs.
- **Loading state.** `AppModel.isLoadingWalkingRoutes` drives a spinner and
  “Finding walking routes…” in the itinerary and the map trip card; the loading
  leg's icon shows a small `ProgressView`.
- **Consistent walk time and light walk-leg detail.** `WalkingRoute` resolution
  replaces each real walk leg with MapKit duration and measured distance
  (`TransitJourneyLeg.replacingWalk(with:)`), updates `walkMinutes`,
  `totalMinutes` and `arrival` (`TransitJourney.updatingWalking(using:)`) and
  re-ranks the visible offers. The selected journey, list entry and Live
  Activity all read this refined copy. Approximate fallbacks keep the planner's
  estimate and are labelled as such. The itinerary shows the measured distance
  and “street route” / “approx. connector”, or “walking route unavailable” when
  there is no drawable route; `WalkingRoute` minutes feed the Live Activity's
  walking phase.
- **Re-rank/live refresh keeps real durations.** `rerankTransitJourneys()`
  re-applies cached real walks to scheduled journeys before live re-pricing and
  ranking, so a live refresh cannot revert a refined walk to the estimate.

### Evidence

- `Tests/WalkingRouterTests.swift` (stubbed provider/water checker): real route
  accepted, transient failures retried and cached, fallback only short + dashed,
  failed long walk returns no line, over-water fallback returns no line,
  implausible MapKit result rejected, real duration replaces estimate and
  rebuilds total/arrival, approximate fallback keeps estimate.
- `Tests/JourneyOverlayTests.swift`: unrefined journey draws zero walk segments;
  real routes cover access, transfer and egress with 3-point geometry; short
  approximate connector is marked approximate; long approximate connector is
  rejected; empty route has no segment.
- Step 1 full test run:
  `Executed 66 tests, with 0 failures (0 unexpected)` — `** TEST SUCCEEDED **`.
- Commit: `Step 1: Use real MapKit walking geometry for every walk leg`.

## Step 2 — Current-leg progress model

### What changed

- **Pure model-layer `TripProgress`.** Added
  `Sources/Models/TripProgress.swift` with `TripProgressPhase`
  (`walkingToStop`, `waitingAtStop`, `onBoard`, `transferWalk`, `arrived`) and a
  deterministic `TripProgress.advance(previous:journey:store:now:location:liveETA:)`.
  It owns no UI, network or ActivityKit state.
  - Uses the start/departure/arrival schedule, access and transfer walk minutes,
    GPS distance to the current boarding stop and alighting stop, and a live bus
    ETA dictionary keyed by leg id.
  - Boarding-stop radius is 40 m and alighting-stop radius is 80 m, each with a
    1.6× hysteresis latch (`nearBoardingStop`, `nearAlightingStop`) so a small
    GPS wobble around the threshold cannot flip the flag every tick.
  - `rideIndex` and `phase` only move forward. Once `arrived`, the state is
    terminal; old timestamps, jitter near previous stops and stale live updates
    cannot move it backwards.
  - A live ETA shifts both departure and arrival for that ride. The learned
    delay (`rideDelay`) is carried after boarding so a feed gap when the bus
    leaves the stop cannot make the rider “arrive” at the old scheduled time.
  - Reaching the boarding stop early (within 40 m) starts `waitingAtStop` early;
    alighting within 80 m after departure advances to the transfer walk before
    a late scheduled arrival.
- **AppModel integration.** `AppModel` now owns
  `@Published private(set) var tripProgress`, advances it once per `refresh()`
  and on follow start, and pushes automatic phase/leg changes into the focus
  fields: `focusedLegID`, `selectedRouteIndex`, `selectedDirectionID`,
  `selectedStopIndex`, `trackedDestinationIndex`, `journeyRouteIndex` and live
  vehicle rebuilding.
  - Auto-advance to leg 2 updates the highlighted route, line colour, route
    overlay highlight, live vehicles, ETA, stops-away, and camera (`mapFocusToken`).
  - `focusLeg(_:)` now accepts any ride leg. A manual tap sets
    `manualFocusedLegID` and survives ticks while the progress key is unchanged;
    the next automatic phase/leg change clears it so automatic changes win again.
  - `liveArrival(forJourney:)` uses only the focused/current leg, so ETA and
    stops-away never come from a later leg. While following, only the focused
    leg's live buses are appended.
  - `JourneyOverlayBuilder` now marks the focused leg as `.userLeg` (opaque,
    white casing) and other ride legs as `.otherLeg` (receded). The overlay id
    includes focus + a monotonic revision, fixing stale map overlays when walk
    geometry or focus changes.
- **Map/UI.**
  - `TransitMapView` frames the focused ride leg (plus its followed vehicle)
    instead of the whole journey, refits on automatic focus changes, and renders
    `.otherLeg`/`.fullLine` more faintly than the focused `.userLeg`.
  - The itinerary marks the focused ride leg with a `CURRENT` capsule and badge
    outline and lets any ride row be tapped for focus. The map trip card
    highlights the focused route badge and shows the current `TripProgress`
    phase and leg number while following.

### Evidence

- `Tests/TripProgressTests.swift`:
  - two-ride journey ticks every 15 s through all seven phase/leg transitions
    (`walkingToStop` → `waitingAtStop` → `onBoard` → `transferWalk` →
    `waitingAtStop` → `onBoard` → `arrived`) and asserts `rideIndex` advances
    from 0 to 1 at the transfer;
  - GPS jitter test: 30 m latches at-stop/waiting early, 55 m stays latched
    (hysteresis), 70 m clears the latch without moving the phase backwards,
    old-stop and old-timestamp jitter cannot move past `onBoard`/`transferWalk`
    or undo `arrived`;
  - 80 m alighting test: 95 m stays on board, 75 m after departure advances to
    `transferWalk` on leg 2;
  - hysteresis latch tests for 40/64 m and 80/128 m boundaries;
  - late bus test: 10 min late live ETA keeps the rider in `waitingAtStop` past
    the scheduled departure, boards at the live ETA, carries the delay after the
    live feed drops, and leaves leg 1 only at the delayed arrival.
- `Tests/JourneyOverlayTests.swift`: focused leg is `.userLeg`, the other ride
  leg is `.otherLeg`, and overlay id includes focus/revision.
- Step 2 full test run:
  `Executed 72 tests, with 0 failures (0 unexpected)` — `** TEST SUCCEEDED **`.
- Commit: `Step 2: Add current-leg TripProgress model and leg focus`.

## Step 3 — All-mode Live Activity, capabilities, Watch, widgets, notifications

### Read-only GTFS-RT check (EAV and Trenitalia)

Checked the public data pages only; no private endpoints were probed and nothing
was scraped.

- **EAV.** <https://www.eavsrl.it/open-data/> publishes its GTFS under the
  **Italia Open Data Licence 2.0** (`https://www.dati.gov.it/iodl/2.0/`). The
  page describes static GTFS text files (`agency`, `calendar_dates`,
  `frequencies`, `routes`, `shapes`, `stops`, `trips`, `stop_times`) updated
  monthly, plus the `google-transit.zip` static download on wimob. It lists
  **no GTFS-Realtime / vehicle-position feed** and no realtime endpoint or
  licence for one. EAV rail, Cumana, Circumflegrea and Faito therefore remain
  scheduled.
- **Trenitalia.** The only clearly licensed GTFS-RT feed found is
  **Trenitalia France** on `transport.data.gouv.fr` (a French open-data portal
  with its own licence and feed). That feed does not cover Trenitalia services
  in Campania and is not a Napoli regional feed. No clearly public,
  GTFS-RT-licensed feed for Trenitalia Italy / Campania regional trains was
  found. Trenitalia, metro Line 2 and the other rail modes therefore remain
  scheduled.
- **Consequence applied in code.** No new realtime client was added. The map's
  moving-vehicle dots remain ANM surface buses/trolleybuses only. The Live
  Activity and Watch cards for metro/rail/tram/funicular/EAV/Trenitalia carry a
  visible **SCHEDULED** badge and no live-vehicle dot; scheduled times and
  countdowns still work.

### What changed

- **One capability split, no invented live data.**
  `Sources/Features/LiveCapability.swift` keeps the old bus-only
  `supports(route/leg/journey)` rule for map vehicles and live ETAs. New
  `supportsTripActivity(leg/journey)` accepts every `ride` leg (bus, trolleybus,
  metro, rail, tram, funicular, EAV, Trenitalia). A trip activity is not a live
  claim: the payload carries `isRealtime` separately, and only ANM surface buses
  can set it.
- **Shared Live Activity payload.** `Sources/Models/TripActivityAttributes.swift`
  now mirrors the five `TripProgressPhase` values and adds `legIndex`,
  `legCount`, `isRealtime`, `isScheduled`, `updatedAt` and the line colour. It
  also defines the `howtogo://trip` deep link.
- **Builder from the current leg.** `Sources/Features/TripActivityBuilder.swift`
  selects `journey.rideLegs[progress.rideIndex]`, uses the live ETA only for that
  ride, shifts departure/arrival by the learned `rideDelay`, writes phase-specific
  copy (walk/transfer walk, waiting, on board with stops remaining, arrived) and
  labels scheduled vs live. `staleDate` is still at least two minutes ahead and
  never before arrival.
- **Same activity across legs and relaunches.**
  `Sources/Features/TripLiveActivityController.swift` adopts an existing
  ActivityKit activity with the same `journeyID` and updates it in place, so
  auto-advancing from leg 1 to leg 2 (or reopening the app) does not flash a
  second lock-screen card. Activities for other journeys are ended.
- **Follow any planned trip.** `AppModel.canFollowTrip` and `toggleRiding()` now
  accept scheduled journeys. The map button says **Follow bus** when the current
  leg is a live ANM bus and **Follow trip** otherwise. While riding a scheduled
  leg, `TripProgress` still drives phase/leg changes. When the trip advances to a
  new ride, the previous focus vehicle is cleared and `syncFocusVehicleWithCurrentLeg`
  re-adopts the new leg's live bus before the stale-feed fallback can end the
  trip.
- **One local notification per upcoming leg.**
  `Sources/Features/TripNotificationPlanner.swift` is a pure planner that emits
  one `TripNotificationPlan` per not-yet-boarded ride leg, using identifier
  `howtogo.leg.<legID>`. A live ANM bus leg uses its measured ETA; every
  scheduled leg says “scheduled” and its timetable time. `AppModel` replaces
  pending per-leg requests whenever following starts, progress advances,
  permission is granted or the realtime feed refreshes, and cancels them on stop
  or arrival. Foreground notifications still use
  `NotificationDelegate.willPresent` with `[.banner, .sound, .list]`.
- **Lock screen + Dynamic Island parity.**
  `WidgetExtension/TripLiveActivityWidget.swift` renders, in the lock screen,
  expanded, compact and minimal presentations: the line-colour badge, phase
  title/symbol, “Leg N of M”, boarding → alighting stops, the phase message,
  stops remaining while on board, a **LIVE**, **SCHEDULED** or **STALE** badge,
  and “Updated hh:mm”. The whole activity is a `widgetURL(TripActivityLink.url)`
  deep link; `AppModel.handleDeepLink` opens the current leg on
  `howtogo://trip` and keeps the existing saved-place links.
- **Watch current-leg content.**
  `Sources/Watch/WatchPayloads.swift`, `PhoneWatchSession.swift` and
  `WatchApp/WatchRootView.swift` mirror all five phases and the leg number/count,
  and show `LIVE`/`SCHEDULED` plus the same phase message and stops. The watch
  still has no BusOne/network client.

### Evidence

- `Tests/TripActivityTests.swift`:
  - activity attributes exist for bus, metro, rail, tram and funicular rides and
    are nil for a walk-only journey;
  - the second leg of a two-ride journey reports `legIndex 2`, `legCount 2`,
    the leg-2 route/stops, scheduled state and no live stops-away;
  - walking and transfer-walk copy uses the refined minutes before that ride;
  - a live ANM bus leg sets `isRealtime`, measured departure and stops-away;
  - arrived copy, all five phase titles/symbols, stale date, foreground policy
    and the `howtogo://trip` deep link are covered.
- `Tests/TripNotificationPlannerTests.swift`: one reminder per upcoming leg,
  identifiers under `howtogo.leg.`, scheduled wording, no reminder for a boarded
  leg, no reminders after arrival, waiting-at-stop immediate reminder and live
  bus measured-ETA wording.
- `Tests/LiveCapabilityTests.swift`: every ride mode supports a trip activity;
  a walk-only journey does not; bundled Line 2 supports an activity but remains
  not live for map vehicles.
- `Tests/WatchSyncTests.swift`: five watch phases, leg index/count and
  scheduled flag round-trip through the watch payload.
- `Tests/WalkingRouterTests.swift`: refined walk minutes still feed the shared
  activity builder.
- Step 3 full test run:
  `Executed 86 tests, with 0 failures (0 unexpected)` — `** TEST SUCCEEDED **`.
- `HowToGoWatch` scheme build: `** BUILD SUCCEEDED **`.
- Commit: `Step 3: Add scheduled-trip Live Activities, per-leg reminders and watch content`.

## Step 4 — Live Activity wiring audit

### Audit result

| Item | Checked value | Result |
| --- | --- | --- |
| Widget bundle | `WidgetExtension/HowToGoWidgets.swift` `@main WidgetBundle` contains `HowToGoWidget()` and `TripLiveActivityWidget()` | present |
| Shared attributes | `Sources/Models/TripActivityAttributes.swift` compiled into both the app (via `Sources`) and the widget extension (explicit source in `project.yml`) | present |
| App Info.plist | `NSSupportsLiveActivities = true`, `NSSupportsLiveActivitiesFrequentUpdates = false`, `CFBundleURLSchemes = [howtogo]` | present |
| Built app Info.plist | `CFBundleIdentifier = com.EmadShakerTamrin.HowToGo`, same two Live Activity keys, `true` / `false` | verified in `build/Build/Products/Debug-iphonesimulator/HowToGo.app/Info.plist` |
| Widget Info.plist | `NSExtensionPointIdentifier = com.apple.widgetkit-extension`, `CFBundleIdentifier = com.EmadShakerTamrin.HowToGo.widgets` | verified in the built `.appex` |
| App Group | `group.com.emad.howtogo` in `Support/HowToGo.entitlements` and `Support/HowToGoWidgets.entitlements` | present |
| Bundle ids | app `com.EmadShakerTamrin.HowToGo`, widget `.widgets`, watch `.watchkitapp`, tests `.tests`; team `CX3KTQP74T` in `project.yml` | unchanged |
| Watch wiring | `WKCompanionAppBundleIdentifier = com.EmadShakerTamrin.HowToGo`, `WKApplication = true` | present |
| Activity updates | `Activity.request(..., pushType: nil)`; no APNs token or backend call | intentional |

Nothing was missing, so no wiring fix was required. A new
`Tests/LiveActivityWiringTests.swift` audits these files and the built-product
keys so a future plist/project edit cannot silently drop them.

### Simulator test steps

1. Build and install the app:
   `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project HowToGo.xcodeproj -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build CODE_SIGNING_ALLOWED=NO test`
   then run `HowToGo` from Xcode on the same iPhone simulator.
2. Set a location with **Features → Location → Custom Location** (for example
   Piazza Dante, 40.8467, 14.2545) or keep `SKIP_LOCATION=1` for the demo
   location. The trip button appears on the map card.
3. Plan a **metro / Line 2** or other scheduled journey and tap **Follow trip**.
   The label is **Follow bus** only when the current leg is a live ANM bus.
4. Lock the simulator with **Device → Lock** (⌘L). The lock screen shows the
   Live Activity with the current leg, line-colour badge, stops, phase message,
   **SCHEDULED** badge and **Updated HH:MM**. For a live ANM bus leg it shows
   **LIVE** instead, with stops-away.
5. On a Dynamic Island device/simulator (iPhone 14 Pro or newer), background the
   app: the compact presentation shows the line badge and phase symbol. Long-press
   the island for the expanded presentation (leg number, message, boarding →
   alighting stops, status, updated time). The minimal presentation is used when
   another Live Activity is also active.
6. Tap the activity, or run
   `xcrun simctl openurl booted "howtogo://trip"`; the app opens on the current
   leg. If the app was terminated and has no journey state, the link returns
   `false` instead of inventing a destination.
7. Start a two-ride journey and let the schedule pass the transfer. The same
   activity updates to **Leg 2 of M**; it is not replaced by a second card.
8. Notifications: allow notifications, follow the trip, then lock the device.
   Each upcoming ride leg has its own reminder
   (`howtogo.leg.<legID>`); a scheduled leg says “scheduled”, a live ANM leg uses
   the measured ETA. With the app in the foreground, the same reminder shows a
   banner and plays a sound because `NotificationDelegate.willPresent` returns
   `[.banner, .sound, .list]`.
9. Watch: pair the watch simulator
   (`3662207C-D05E-4615-85F8-9505F99075F0`), run the `HowToGoWatch` scheme, and
   follow a trip on the phone. The watch shows the same phase, leg number/count,
   line, stops and **LIVE/SCHEDULED** flag.
10. Widget: add the HowToGo widget to the Home or Lock Screen. The saved-place
    widget still opens `howtogo://route?saved=<id>`; the Live Activity card opens
    `howtogo://trip`.

### Device test steps

1. Select team `CX3KTQP74T` and the four bundle ids above; confirm both App Group
   entitlements resolve to `group.com.emad.howtogo` in the provisioning
   profiles. Live Activities themselves need no separate entitlement; Push-to-start
   would require APNs, which this project deliberately does not use.
2. Install on an iPhone 14 Pro or newer for Dynamic Island coverage, allow
   notifications and location “While Using”, and repeat steps 3–9 above.
3. Lock the phone and confirm the activity remains after the screen turns off.
   Background the app for several minutes: the card keeps its last state and
   eventually shows **STALE** after the two-minute stale date (or at the next
   arrival+10 minute bound) if iOS suspends the app.
4. Disable notifications or Live Activities in Settings and confirm the app
   still follows the trip on the map; the activity simply does not appear.

### Backend and APNs limits

- There is **no backend and no APNs**. Activities are requested with
  `pushType: nil` and updated only when the app runs (foreground refresh or the
  `location` background mode while a trip is followed). There is no remote
  start, remote update, or push-to-start.
- `NSSupportsLiveActivitiesFrequentUpdates = false`, so the project does not
  request the frequent-update budget. A suspended app cannot refresh the card;
  `staleDate` prevents it from looking live forever.
- Local per-leg reminders are ordinary `UNTimeIntervalNotificationTrigger`
  requests, replaced whenever the plan changes and cancelled on stop/arrival.
  iOS limits pending local notifications (64), which is far above the number of
  ride legs this planner produces.
- Background location tracking can be paused by iOS or revoked by the user;
  following a trip never depends on a server being reachable.
- These limits are intrinsic to the no-backend requirement and are not worked
  around by scraping a private operator backend.

### Evidence

- `Tests/LiveActivityWiringTests.swift`: 6 tests covering the app/widget plists,
  App Group entitlements, project bundle ids/team, shared attributes source,
  widget bundle membership, and the lock-screen/Dynamic Island deep-link and
  status parity.
- Step 4 full test run:
  `Executed 92 tests, with 0 failures (0 unexpected)` — `** TEST SUCCEEDED **`.
- Commit: `Step 4: Audit and test Live Activity target wiring`.

## Step 5 — Finish

### README updates

`README.md` now describes the round-3 behaviour instead of the round-2 bus-only
one:

- the itinerary section documents real MapKit walking geometry for access,
  transfer and egress legs, the loading state, the ≤600 m dashed fallback and
  consistent walk times;
- the Live Activity section covers every followed mode, the current leg, the
  **SCHEDULED/LIVE/STALE** badges, “Updated HH:mm”, cross-leg updates, and the
  `howtogo://trip` deep link;
- the Watch section describes current-leg content and leg numbering;
- the arrival section describes one reminder per upcoming ride leg and the
  live-vs-scheduled wording;
- the realtime section records the EAV IODL 2.0 static-only result and the
  Trenitalia France-only GTFS-RT result, so scheduled modes are explicitly not a
  missing feature but a licensing/data fact;
- the target/URL section lists `howtogo://trip`, the project layout lists
  `TripProgress`, `WalkingRouter`, `JourneyOverlayBuilder` and the notification
  planner, and the roadmap checks off the new work.

### Final full test run

Command (the project command used after every step):

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project HowToGo.xcodeproj -scheme HowToGo \
  -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO test
```

Result:

```text
Test Suite 'All tests' passed at 2026-12-15 20:21:48.754.
	 Executed 92 tests, with 0 failures (0 unexpected) in 3.299 (3.321) seconds
** TEST SUCCEEDED **
```

The watch scheme was also built separately:

```text
** BUILD SUCCEEDED **
```

### Checklist summary

- Step 1 — real MapKit walking geometry for every walk leg: **done,**
  `Executed 66 tests, with 0 failures`.
- Step 2 — current-leg `TripProgress` and leg focus: **done,**
  `Executed 72 tests, with 0 failures`.
- Step 3 — all-mode Live Activity, capability split, watch content, widget deep
  link, per-leg reminders, GTFS-RT check: **done,**
  `Executed 86 tests, with 0 failures`.
- Step 4 — Live Activity wiring audit and repeatable audit tests: **done,**
  `Executed 92 tests, with 0 failures`.
- Step 5 — final suite, README and report: **done,** `Executed 92 tests, with
  0 failures (0 unexpected)` — `** TEST SUCCEEDED **`.
- No step needed to be reverted. `main` was never touched; the work is on
  `opencode-round3` only.
