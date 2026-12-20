# HowToGo — improvement report

Previously named Napoli Mappa.

Branch: `opencode-changes` (based on `main` at `bbcb713`)
Date: 14 December 2026
Environment: Xcode 27.2, iPhone 18 Pro simulator, iOS 17 deployment target,
Swift 5 language mode.

The app was already functional when this work started. This report covers the
nine requested improvements in order. Each step was built with:

```bash
xcodegen generate
xcodebuild -project HowToGo.xcodeproj -scheme HowToGo \
  -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

From Step 6 onward the same command with `test` also ran the XCTest target.
Exactly one commit was made per step; none of the work was pushed to `main`.

## Step 1 — live-feed join diagnostic

Commit: `4064d0d`

**Changed**

- `Sources/Data/Realtime/ANMRealtimeClient.swift` — added DEBUG-only
  `logJoinStats(snapshot:store:)`: how many vehicle positions have a `trip_id`,
  how many of those join a bundled trip, and how many trip updates join.
- `Sources/Features/AppModel.swift` — calls the diagnostic after each successful
  fetch.
- `HowToGo.xcodeproj/project.pbxproj` — regenerated.

**Verified**

- Ran against the real BusOne/ANM feed with `xcrun simctl launch --console-pty`.
- `trip_id` matching was **95.7–96.4%** across runs.
- **100%** of matched vehicles joined a scheduled trip.
- **100%** of trip updates joined a scheduled trip.
- Above the ~80% threshold agreed for this project.

**Not verified**

- Match rate at every hour of the day. Late-night/early-morning service can
  legitimately have fewer vehicles and different trip patterns.
- No automated test hits the live feed; the check is DEBUG-only.

## Step 2 — remove unused realtime prototypes

Commit: `c9a325f`

**Changed**

- Deleted `Sources/Data/Realtime/RealtimeProvider.swift` and
  `Sources/Data/Realtime/ViaggiaTrenoClient.swift`.
- `ANMRealtimeClient.clientIdentifier` is now editable instead of a hard-coded
  private constant, so the BusOne client header can carry the correct contact.
- `README.md` — removed references to the deleted prototypes.
- `HowToGo.xcodeproj/project.pbxproj` — regenerated.

**Verified**

- Full simulator build passed after deletion.
- No remaining source references to either type.

**Not verified**

- Nothing runtime-specific was removed, so there was no live behaviour to
  re-test in this step.

## Step 3 — per-line route colours

Commit: `fef9d7d`

**Changed**

- Added `Sources/App/RouteColor.swift` — one `RouteColor` helper. It uses the
  GTFS colour only when the value is real, not white and not too light;
  otherwise it hashes the route id into a fixed 12-colour Okabe–Ito palette.
- Added `OverlayStyle.transit(color:role:)` with `.fullLine` (40% opacity,
  4 pt) and `.userLeg` (solid, 7 pt with a white casing).
- Updated `Sources/Map/TransitMapView.swift`, `Annotations.swift` and
  `VehicleAnnotationView.swift` so overlays, chips and live vehicles use the
  same route colour.
- Updated `Sources/Features/AppModel.swift`, `DirectionsView.swift`,
  `LinePickerView.swift`, `MapScreen.swift` and `DirectionsModels.swift` for
  tinting and the dimmed full-line/user-leg hierarchy.
- Deleted the old `Sources/App/ColorHex.swift`.
- Added a two-line `#Preview` for the directions sheet.

**Verified**

- Simulator build passed.
- Visual checks on a simulated journey covered the dimmed full line, the solid
  boarded leg, the line chips and a tinted live vehicle.
- 116 of 121 bundled routes have `FFFFFF` or an empty colour, so the fallback
  palette is the normal path rather than an edge case.

**Not verified**

- Every one of the 121 routes was not inspected individually; the palette is
  stable and hash-based, not hand-tuned per line.

## Step 4 — live vehicles for every bus leg

Commit: `93c9917`

**Changed**

- `Sources/Features/AppModel.swift`
  - `appendJourneyVehicles()` now attaches a live vehicle to every ANM road leg
    in a journey, not only the first ride.
  - Ignores vehicles older than 120 s and buses that have already passed the
    leg's boarding stop.
  - Added `focusedLegID`, `focusLeg`, `orderedRoadLegs` and
    `LiveVehicle.currentStopSequence` so the map and cards can follow the leg
    the rider is about to board.

**Verified**

- Simulator build passed.
- A demo fixture journey on route 182 showed a live vehicle attached to the
  active bus leg, and the focused-leg state drove the map and card.
- The loop is written to append a vehicle for every road leg, and leg focus is
  keyed by leg identity rather than position.

**Not verified**

- A fixture with two different bus legs and two simultaneously reporting
  vehicles was not available during this work. Multi-leg attachment is covered
  by code inspection and the single-leg fixture, not by a full two-vehicle
  end-to-end run.
- Tapping a later leg was not automated in the simulator.

## Step 5 — arrival countdown, leave time and get-off reminder

Commit: `d61ee2e`

**Changed**

- `Sources/Models/DirectionsModels.swift` — `LiveBusArrival.stopsAway` and
  `leaveInMinutes`, plus `RideProgress`.
- `Sources/Features/AppModel.swift` — ride progress, leave-time calculation,
  local-notification permission and one rescheduled reminder per poll; fixed
  `toggleRiding` to match `live.id`.
- `Sources/Features/DirectionsView.swift` — cards show “N stops away” and
  “Leave in N min”; ride mode shows the next stop.
- `Sources/App/MapScreen.swift` — destination card shows ride progress and
  “Get off in N stops”.
- `DEMO_BOARD` now waits for a realtime vehicle instead of boarding a schedule
  placeholder.

**Verified**

- With `REALTIME_FIXTURE` on route 182, the offer card showed
  “LIVE 182 … in 9 min”, “4 stops away” and “Leave in 9 min”.
- Ride mode showed “Get off in 19 stops · about 28 min” and
  “Next stop: SANT'ANNA DEI LOMBARDI”.
- Following the bus triggered the iOS notification permission prompt.
- The reminder is removed and rescheduled on each poll rather than stacking.

**Not verified**

- Actual delivery of the local notification while the app is backgrounded was
  not waited for. Permission and the scheduling path were verified; delivery
  timing was not.
- The 19-stop fixture is a long ride; a short ride was not separately checked.

## Step 6 — sensible route policy and tests

Commit: `241a47a`

**Changed**

- Added `Sources/Features/SensibleRoutePolicy.swift`:
  - total walk ≤ 25 min;
  - first walk ≤ 12 min unless nothing else works;
  - total ≤ 1.5 × fastest + 10 min;
  - no backtracking beyond 400 m;
  - drop non-final one-stop transfer rides;
  - at most one walking transfer;
  - transfer wait ≤ 20 min;
  - promote an option up to 5 min slower when it has fewer transfers.
  - Limits relax progressively (opening walk, then total walk/duration, then
    the soft rules) instead of returning an empty list.
- `Sources/Features/RoutePlanner.swift` — applies filtering after dominance
  pruning and fewer-transfer ordering after preference ranking.
- Added `Tests/Fixtures/small_transit.json` and
  `Tests/SensibleRoutePolicyTests.swift`.
- `project.yml` + generated project/scheme — added the `HowToGoTests`
  target. Fixtures are loaded with `#filePath`, avoiding bundle-resource setup.

**Verified**

- 7 XCTest cases pass, including:
  - the documented 59-minute, three-vehicle journey (13-minute opening walk,
    16-minute total walk, 2 transfers) survives when it is the only option;
  - a shorter option wins when the opening walk is over 12 minutes;
  - backtracking and one-stop transfer-only rides are dropped;
  - a 25-minute transfer wait relaxes rather than emptying the list;
  - fewer transfers win within 5 minutes.
- `DEBUG_PLAN=1` on a city journey showed raw 58, deduped 57, pruned 31,
  sensible 17 options, with the documented 59-minute option retained.

**Not verified**

- Subjective “would a rider take this?” quality across the whole city. The rules
  are unit-tested on a small timetable and checked on several simulator
  journeys, not against a large golden set of real trip choices.

## Step 7 — planner performance

Commit: `3d25868`

**Changed**

- `Sources/Data/Transit/TransitStore.swift`
  - builds the stop → trip-index table once at load;
  - builds route directions once at load instead of lazily per route;
  - adds a coarse ~550 m spatial grid for `stops(near:within:)`;
  - marks the store `@unchecked Sendable` because all lookup tables are
    immutable after `init`.
- `Sources/Features/RaptorPlanner.swift`
  - each round considers only trips that call at a reachable stop;
  - walking transfers use the spatial grid instead of scanning all 2,374 stops.
- `Sources/Features/AppModel.swift` — runs the planner in a detached
  user-initiated task, off the main actor.
- `Sources/Features/PreferenceEngine.swift`,
  `Sources/Models/DirectionsModels.swift` — `Sendable` conformances for the
  values passed to the detached task.
- `HowToGo.xcodeproj/project.pbxproj` — regenerated.

**Verified**

Measured with `DEBUG_PLAN=1`, origin `40.843,14.230`, `DEMO_TIME=08:00`,
directions sheet open. Two runs per destination, before and after.

| Destination | Before (ms) | After (ms) | Speed-up | Journeys / result |
|---|---:|---:|---:|---|
| AEROPORTO | 853, 848 | 117, 117 | ~7.3× | 6 journeys, same list (41, 42, 49, 53, 55, 58 min) |
| DIREZIONALE | 897, 928 | 151, 146 | ~6.1× | 2 journeys, same list (23, 29 min) |
| GARIBALDI | 908, 897 | 162, 149 | ~5.8× | 1 journey, same result (22 min) |

Planner results were byte-for-byte the same in the printed route/minute list.
The one-time store load rose from 297–308 ms to 374–385 ms because route
directions, the stop index and the grid are now built up front; this is paid
once per launch and saves several hundred milliseconds on every plan.

**Not verified**

- Main-thread smoothness with Instruments. The planner call is now inside a
  detached task and no longer touches UI state, but frame timing during the
  sheet transition was not profiled.

## Step 8 — timetable freshness and holiday profiles

Commit: `344f595`

**Changed**

- `scripts/build_transit_data.py`
  - records `generated`, `service_end` (earliest operator calendar end) and
    per-operator `service_ends`;
  - maps Italian national holidays (including Easter Sunday and Easter Monday)
    to the Sunday profile;
  - avoids choosing a holiday as the representative weekday/Saturday date.
  - `Resources/napoli_transit.json` regenerated with the new metadata.
- `Sources/Data/Transit/TransitStore.swift` — parses `service_end`.
- Added `Sources/Data/Transit/TransitFreshness.swift` — current / stale (>30
  days) / expired / unknown states and banner text.
- `Sources/Features/AppModel.swift` — exposes `dataFreshness`.
- `Sources/App/MapScreen.swift` — visible warning banner under the search bar.
- Added `.github/workflows/refresh-gtfs.yml` — weekly / manual workflow that
  runs `scripts/fetch_feeds.sh` and `scripts/build_transit_data.py`, commits to
  a `refresh-gtfs` branch and opens a PR. It does not push to `main`.
- Added `Tests/TransitFreshnessTests.swift` — 8 cases for age, service end,
  unknown dates, national holidays and Easter.
- `HowToGo.xcodeproj/project.pbxproj` — regenerated.

**Verified**

- 8 freshness/holiday tests pass; the full suite is 15 tests, 0 failures.
- Current bundle metadata: generated `2026-12-14T12:39:15Z`, `service_end`
  `2026-12-31` (ANM), with EAV listed separately as `2030-12-31`.
- With a temporarily backdated copy of the bundle (generated 1 October 2026),
  the map showed “Transit data is 74 days old — times may have changed.”
  The original bundle was restored and the normal launch shows no banner.
- Easter dates were checked against known values: 2024-03-31, 2025-04-20,
  2026-04-05.

**Not verified**

- The GitHub Actions workflow has not run on GitHub yet. It is valid YAML and
  its commands work locally, but the first scheduled/manual run is still needed.
- Holiday behaviour was unit-tested with fixed dates, not observed on an actual
  Italian holiday with a refreshed live feed.
- `service_end` uses the earliest operator calendar (ANM, 2026-12-31). EAV's
  calendar extends to 2030, so the banner will warn when the ANM data runs out
  even though EAV data is still valid. This is deliberate: after that date the
  bundle mixes fresh and stale operators.

## Step 9 — documentation

Commit: the `Step 9` commit on `opencode-changes`.

**Changed**

- `README.md`
  - updated “What works today” for every feature added in Steps 1–8;
  - documented the sensible route policy, per-line colours, live vehicles on
    every bus leg, countdowns/reminder, freshness and holidays;
  - added the test command and `DEBUG_PLAN=1`;
  - completed the debug-flag table (`DEMO_TIME`, `DEMO_DESTINATION`,
    `DEBUG_PLAN`);
  - updated data sources, freshness workflow, project layout and roadmap.
- Added `REPORT.md` (this file).

**Verified**

- README commands and flags were checked against the source.
- Final build and the 15-test suite pass.
- Branch `opencode-changes` is pushed to the private GitHub repository; `main`
  is untouched.

**Not verified**

- The README screenshots were not regenerated; they are the existing reference
  images from the working app.

## Post-report update — HowToGo name and app icon

After the nine steps, the app was renamed from Napoli Mappa to **HowToGo** and
the supplied light/dark artwork was added as the app icon.

**Changed**

- `project.yml`, `HowToGo.xcodeproj` and the shared scheme — project, app
  target, test target (`HowToGoTests`) and scheme are now `HowToGo`; bundle id
  is `com.emad.howtogo`.
- `Support/Info.plist` — display name and location permission text use
  `HowToGo`.
- `Sources/App/HowToGoApp.swift` — renamed from `NapoliMappaApp.swift`; the
  `@main` type is `HowToGoApp`.
- `Resources/Assets.xcassets/AppIcon.appiconset/` — added
  `AppIcon-Light.png` and `AppIcon-Dark.png`, both 1024×1024 PNG converted from
  the supplied 2048×2048 JPEGs. `Contents.json` declares the dark image with
  the `luminosity` / `dark` appearance.
- `Tests/*` — `@testable import HowToGo`.
- `AppModel` notification id, BusOne client identifier, script comments,
  `.gitignore`, README and this report — updated for the new name.

**Verified**

- `xcodebuild -project HowToGo.xcodeproj -scheme HowToGo … test` passes all
  15 tests.
- Built `HowToGo.app` has `CFBundleDisplayName = HowToGo` and
  `CFBundleIdentifier = com.emad.howtogo`.
- `assetutil --info` on the built `Assets.car` lists both `AppIcon-Light.png`
  (no appearance) and `AppIcon-Dark.png` (`UIAppearanceDark`).
- The simulator Home Screen shows the HowToGo icon and label.

**Not verified**

- Visually switching the Home Screen between the Light and Dark icon styles was
  not automated; both renditions are present and compile into the asset
  catalog.

## Constraints and remaining risk

- **No backend, personal non-commercial project.** The app still uses only the
  bundled GTFS feed and BusOne Proxy's free personal-use GTFS-Realtime feed.
- **BusOne attribution and headers are intact.** The client identifier is now
  editable, but `X-BusOne-Client` and `X-BusOne-Use: personal` are still sent.
- **No private endpoint scraping.** No Gira Napoli / ANM GO / internal ANM AVL
  endpoint was added. The only realtime source remains BusOne Proxy.
- **Bundle format changed with both sides.** `scripts/build_transit_data.py`
  and `TransitStore` were changed together for `service_end`.
- **Live data claims.** The real-feed join diagnostic (Step 1) and the route 182
  fixture (Step 5) were actually run. Multi-bus-leg live behaviour and actual
  notification delivery are not claimed as verified.
- **App Store distribution remains blocked** by the BusOne commercial-use
  requirement. Development and personal use are unaffected.
