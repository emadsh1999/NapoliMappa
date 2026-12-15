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
- [ ] **Step 2 — Current-leg progress model.** Add a pure, testable
  `TripProgress` model owned by the model layer with phases
  `walkingToStop`, `waitingAtStop`, `onBoard`, `transferWalk`, `arrived`; use
  start time, location, live ETA and schedule; thresholds ~40 m at the stop and
  ~80 m for alighting; hysteresis; never move backwards; add a 2-ride journey
  test covering all phases, GPS jitter and late buses. Make focused leg,
  highlighted line colours, map camera, live vehicles, ETA and stops-away follow
  the current leg; auto-advance to leg 2; preserve manual tap focus but let
  automatic phase changes win again.
- [ ] **Step 3 — All-mode Live Activity, capabilities, Watch, widgets,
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
- [ ] **Step 4 — Live Activity wiring audit.** Verify the Live Activity target
  wiring (`WidgetBundle`, shared attributes, Info.plist keys,
  `NSSupportsLiveActivitiesFrequentUpdates = false`, entitlements/App Group/
  bundle ids), fix anything missing, and document exact simulator/device testing
  steps and backend/APNs limits.
- [ ] **Step 5 — Finish.** Run the full suite with the project command, paste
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
