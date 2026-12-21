# Round 16 — Live moving buses return to the journey map (`opencode-round14`)

**Branch:** `opencode-round14` (follow-up to Round 15; `main` untouched).

## Problem

After Round 15 scoped the map to the picked journey, transit lines and
stations were correct but the moving bus markers could disappear. Reproducing
the R2 → L1 journey to Piazza Garibaldi at 12:00 showed
`vehicles=0 pins=0` even though the route overlay and its L1 station badges
were drawn. Single-line browsing in the matching direction still showed one
live bus.

Two independent filters were causing the empty map:

1. `RealtimeCoordinator.rebuildVehicles` treated a fresh live snapshot as
   authoritative even when that snapshot had no bus reporting on the focused
   line/direction. For the R2 journey leg (direction 1) the live feed only had
   an R2 bus in direction 0, so the result was intentionally set to an empty
   list instead of falling back to timetable estimates.
2. `appendJourneyVehicles` and `JourneyMapScope.includes` dropped live buses
   whose feed direction differed from the picked leg, and `appendJourneyVehicles`
   also hid buses that had already passed the rider's boarding stop. A busy
   line could therefore look completely empty on the map.

## Fix

- `RealtimeCoordinator.rebuildVehicles` now keeps using live vehicles when any
  are reported for the focused route/direction. If the feed is fresh but none
  are reporting there, it falls through to the existing timetable-interpolated
  vehicles (drawn without the live dot) so the route still shows moving
  vehicles; `feedStatus` remains `.live` because the feed itself succeeded.
- `RealtimeCoordinator.appendJourneyVehicles` appends live buses for every
  picked road leg in either direction and no longer hides buses that already
  passed the boarding stop. Which bus is catchable stays the job of the live
  arrival ETA; the map is a live view of the picked line. `matchedLiveTrip`
  uses the vehicle's own direction when the feed provides one.
- `JourneyMapScope.includes` scopes map vehicles to the journey's picked route
  lines, ignoring direction; unrelated lines' vehicles still stay hidden.
  Rail-station, line and bus-stop journey scoping from Round 15 is unchanged.
- `MapCardView.feedLine` distinguishes live buses from timetable estimates on
  a live feed: it shows the live count when buses are reporting, and says
  `No ANM bus reporting · N buses on timetable estimate` when the moving
  markers are estimates rather than live GPS buses.

## Tests

- `RealtimeCharacterizationTests` (Swift Testing):
  - `freshFeedWithoutFocusedBusUsesTimetableVehicles` — a fresh snapshot with
    only the opposite-direction R2 bus produces non-empty, non-realtime
    scheduled vehicles for the focused direction, keeps `feedStatus` live and
    moves those vehicles between refresh ticks.
  - `journeyAppendKeepsLiveBusesOnPickedRoute` — a live bus that already
    passed boarding and a live bus in the opposite direction on the picked
    route are both appended (`live-past`, `live-opposite`), an unrelated line
    is skipped, and `JourneyMapScope` keeps both picked buses.
- `JourneyMapScopeTests.vehiclesFollowPickedLegs` now asserts both directions
  on a picked route stay while another line's vehicle is dropped.
- Existing Round 15 station/line scope tests remain unchanged.

## Verification

- Targeted unit run (`-only-testing:HowToGoTests`): `** TEST SUCCEEDED **` —
  190 XCTest tests, 0 failures; 134 Swift Testing tests in 26 suites passed.
- `./scripts/lint.sh`: exit 0.
- Full suite (`xcodebuild … test`, Debug, iPhone 18 Pro simulator
  `D2500FA1-…`, `CODE_SIGNING_ALLOWED=NO`) run twice in a row:
  - Run 1: `** TEST SUCCEEDED **` — 190 XCTest tests, 0 failures; 134 Swift
    Testing tests in 26 suites passed; 16 XCUITests, 0 failures.
  - Run 2: `** TEST SUCCEEDED **` — 190 XCTest tests, 0 failures; 134 Swift
    Testing tests in 26 suites passed; 16 XCUITests, 0 failures.
- Unsigned Release build (`-configuration Release`,
  `generic/platform=iOS`, `CODE_SIGNING_ALLOWED=NO`): `** BUILD SUCCEEDED **`
  with no compiler warnings (only Xcode's AppIntents metadata-skip notice
  because the app does not link AppIntents).
- Simulator check with the R2 → L1 journey to Garibaldi
  (`DEMO_DIRECTIONS=GARIBALDI`, `DEMO_DIRECTIONS_SHEET=0`,
  `DEMO_TIME=12:00`, `DEMO_HIDE_STOP_CARD=1`): the debug status reported
  `stations=21 busStops=4 overlays=7 vehicles=4 pins=4 route=43 dir=1`, and
  the map showed four orange R2 bus markers (including the live bus with its
  green dot) after dragging the sheet to the compact detent. Two captures
  ten seconds apart showed the markers moving. The checked screenshot is
  saved as `docs/shot-r16-journey-vehicles.jpg`; `docs/` stays under 2 MB.
