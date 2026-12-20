# Round 15 — Map shows only the picked journey's lines, stations and vehicles

**Branch:** `opencode-round14` (continues after the Round 14 tip; `main`
untouched).

## Problem

After choosing a destination and picking a transit route, the map still drew
every rail station in the city (each ringed with all the lines serving it) and
could draw vehicles outside the picked journey. The fixed station layer came
from `StopPlanBuilder` always emitting every rail station in `StationIndex`,
regardless of the selected journey. Bus stops were already limited to the
picked line, but rail stations were not.

## Fix

- `StopPlanBuilder` now checks `JourneyMapScope.railRouteIndices(for:store:)`
  while a journey is selected and builds station entries only for stations
  served by the journey's own rail ride legs. Every other line's stations are
  left out of the plan, so their badges and labels are removed by the existing
  visible-region diff.
- Picked-route station entries carry only the picked line(s): `ringColors`,
  displayed line names, badge mode symbol/name and the (now mutable)
  `StationAnnotation.lines` are all filtered to those route indices, so an
  interchange badge no longer shows or announces unrelated lines. Stations on
  the picked route bypass the base-map zoom importance threshold
  (`isOnPickedRoute`) so the whole picked line stays readable.
- Bus stops and transfer labels were already limited to the journey's legs;
  with the rail filter a bus-only journey now shows no rail station badges at
  all.
- `JourneyMapScope.vehicles(_:for:)` filters map vehicle annotations to the
  journey's picked ride legs (matching route and, when present, direction).
- Idle and single-line browsing keep the existing zoom-filtered base station
  layer; nothing changes for those states.
- `TransitMapView` tooltip/subtitle and VoiceOver accessibility labels use the
  filtered line list, and `syncVehicles` uses the journey-scoped vehicle list.

## Tests

- `StationLayoutTests`:
  - `journeyRailStationsOnly` — a picked L1 journey produces exactly the
    bundled stations that serve L1 (fewer than all rail stations), all
    labelled/coloured for L1 with `isOnPickedRoute`, and the boarding station
    has role `.boarding`.
  - `journeyBusStopsOnly` — a picked bus journey has zero rail stations and
    only its bus line's stops.
  - `journeyMixedLegsScope` — a bus + rail journey keeps only the rail leg's
    stations and the bus leg's stops.
- New `JourneyMapScopeTests`:
  - vehicles on other routes or in the wrong direction are dropped while
    picked-leg vehicles remain, and `nil` journey leaves the list untouched;
  - rail scope includes only rail-like legs, not bus legs.

## Verification

- `xcodegen generate`: regenerated the project with the new
  `JourneyMapScope.swift` and `JourneyMapScopeTests.swift` files.
- `./scripts/lint.sh`: exit 0.
- Full suite (`xcodebuild … test`, Debug, iPhone 18 Pro simulator
  `D2500FA1-…`, `CODE_SIGNING_ALLOWED=NO`) run twice in a row:
  `** TEST SUCCEEDED **` both times — **190 XCTest, 0 failures; 132 Swift
  Testing tests in 26 suites passed; 16 XCUITests, 0 failures**.
- Unsigned Release build (`-configuration Release`,
  `generic/platform=iOS`, `CODE_SIGNING_ALLOWED=NO`): `** BUILD SUCCEEDED **`
  with no warnings.
- Simulator visual check with a real destination + route (R2 → L1 to Piazza
  Garibaldi, `DEMO_DIRECTIONS=GARIBALDI`, `DEMO_DIRECTIONS_SHEET=0`,
  `DEMO_HIDE_STOP_CARD=1`, with the directions sheet still shown on the lower
  half): the map above the sheet drew only the picked L1 stations, all yellow
  and using the L1 badge; unrelated line-coloured stations were gone, and the
  debug status reported `stations=21 busStops=4 overlays=7`. The checked
  screenshot is saved upright as `docs/shot-r15-journey-scope.jpg`; `docs/`
  remains under 2 MB.
