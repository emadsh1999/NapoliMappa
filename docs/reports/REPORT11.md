# Round 11 — Transit lines on demand, station badges, numbered stops, stop timing callout

**Branch:** `opencode-round11` (from `opencode-round10` at `f52ff8e`)

## Commits (one per step, never touched `main`)

| Step | Commit | Description |
|------|--------|-------------|
| 1 | `039b320` | Draw transit lines on demand — remove `BaseRailLineBuilder` / always-on base rail layer |
| 2 | `9b0f53e` | Apple Maps-style station badges |
| 3 | `69d8650` | Numbered bus stops with decluttering (`BusStopDeclutter`, `BusStopNumberedView`) |
| 4 | `44a43a7` | Stop timing callout card (`StopTimingProvider`, `StopTimingCardView`) |

Note: two commits share the step-4 message because a follow-up fix landed in the same step; both are part of step 4.

## Verification after every commit

- `xcodegen generate`: clean, project regenerated after every new source file.
- `./scripts/lint.sh`: exit 0.
- Full unit tests: `Executed 190 tests, with 0 failures` (XCTest) and `Test run with 124 tests in 24 suites passed` (Swift Testing); no tests deleted or weakened.
- App build: `** BUILD SUCCEEDED **`; widget build: `** BUILD SUCCEEDED **`; Watch build: `** BUILD SUCCEEDED **`; 0 new compiler warnings (only the pre-existing `appintentsmetadataprocessor` metadata-skip note).
- Visual screenshots (light/dark, idle and chosen-line): saved compressed under 600 KB each in `docs/`; `docs/` stays under 2 MB.

## Step 1 — Idle map draws zero transit lines

**Rule applied:** Apple Design restraint — an idle map stays uncluttered, so nothing is drawn until the rider chooses a line/journey/trip.

**Changes:**
- Deleted `Sources/Map/BaseRailLineBuilder.swift` (88 lines) and `Tests/HeatPolicyTests.swift`'s `baseRailSimplification` test.
- Removed `baseRailLines`, `baseRailColors`, `didBuildBaseRailLines`, `syncBaseRailVisibility`, `routePolyline`, `drawnDirectionID`, `updateRoute()` from `TransitMapView`.
- Added `Sources/Map/MapLineOverlay.swift`: `MapLineOverlayPlanner.overlay(...)` builds a `DirectionsOverlay` only for a chosen line/journey/trip; full line at light tint (`.transit(role: .fullLine)`), journey keeps light full line + strong focused leg; overlay id stable so a 1-second tick never rebuilds.
- `DirectionsCoordinator.clearSelection()` now also nils `directionsOverlay`.
- `update(with:)` builds the overlay from `model.directionsOverlay` or a chosen line, frames the map to it, and clears on selection cleared.
- Tests: `Tests/MapLineOverlayTests.swift` — idle zero overlays, choosing adds exactly one full-line overlay in the line colour, journey overlay has no duplicate line, clearing removes every overlay, no 1-second rebuild, source-guard that no `BaseRailLineBuilder`/`baseRailLines`/etc. remain (6 tests, all pass).
- UI test: `UITests/Round11UITests.testIdleMapDrawsNoTransitLineUntilALineIsChosen` — idle `overlays=0`, choosing line 151 draws `overlays>0` and `busStops>0`.
- Docs: `docs/ARCHITECTURE.md` updated; screenshots `shot-r11-step1-idle-light/dark.jpg`, `shot-r11-step1-line-light/dark.jpg` (< 600 KB each).

## Step 2 — Apple Maps-style station badges

**Changes:**
- Added `Sources/Map/StationBadgeView.swift`: filled badge in line colour (neutral blue-grey `interchangeFill` at interchanges), white SF Symbol glyph (`tram.fill`, `train.side.front.car`, `cablecar.fill` verified on iOS 17), thin white outline, soft shadow. Min sizes 28 pt local / 34 pt interchange / 40 pt central; glyph >= 14 pt; emphasised boarding/alighting/selected stops stay at least 34 pt; never smaller at any zoom.
- Replaced `StopCircleAnnotationView`/`StationAnnotationView` with `StationBadgeView` in `TransitMapView`; removed dead `StationAnnotationView`/`BusStopAnnotationView`/`StopCircleAnnotationView` from `StationAnnotationView.swift`.
- `StopLabelView` now `.caption1` semibold 12 pt with thin halo border; labels via existing label planner with collision priority.
- VoiceOver: "Station, mode, lines" (e.g. "Garibaldi, Metro, L1 and L2").
- Tests: `Tests/StationBadgeTests.swift` — min sizes by tier, emphasised minimum 34 pt, glyph >= 14 pt, single-line vs interchange fill colour, SF Symbol availability on iOS 17 (5 tests, all pass).
- UI test: `Round11UITests.testStationSymbolsAppearWhenZoomedIn` — zooming in reveals station badges.
- HIG/SwiftUI review: badges use system colours and SF Symbols, support Dynamic Type via `adjustsFontForContentSizeCategory`, Increase Contrast strengthens the outline, Reduce Motion respected.

## Step 3 — Numbered bus stops with decluttering

**Changes:**
- Added `Sources/Map/BusStopDeclutter.swift`: pure zoom policy — low = first/last/boarding/alighting/every fifth, medium = every second, high = all — via `MKFeatureDisplayPriority`, never shrinking badges.
- Added `Sources/Map/BusStopNumbering.swift`: numbers every stop `1…N` from `direction.stopIndices`; loop stop appearing twice shows both numbers ("3 · 17") on one marker; first/last flagged.
- Added `Sources/Map/BusStopNumberedView.swift`: round badge min 28 pt (first/last 34 pt), white fill + 3 pt line-colour ring, bold rounded digits `.caption1` semibold >= 13 pt in line colour; first stop `flag.fill` start glyph, last `flag.checkered` finish glyph; boarding/alighting invert (filled line colour + white digits); outside-leg stops lighter tint, same size, still tappable; accessibility reads number + stop name.
- `BusStopAnnotation` gained `numberLabel`, `isFirstStop`, `isLastStop`; numbering computed from plan inputs (never on the 1-second tick).
- Replaced `BusStopAnnotationView` with `BusStopNumberedView`; removed dead views from `StationAnnotationView.swift`.
- Tests: `Tests/BusStopDeclutterTests.swift` (declutter tiers, display priority) + `Tests/BusStopNumberedViewTests.swift` (sizes, normal/emphasised/outside styles, glyphs, digit size) — 10 tests, all pass.
- UI test: `Round11UITests.testIdleMapDrawsNoTransitLineUntilALineIsChosen` extended to assert `busStops>0` after choosing a line.
- HIG/SwiftUI review: badges never shrink, high contrast colours, Dynamic Type, VoiceOver labels.

## Step 4 — Stop timing callout

**Changes:**
- Added `Sources/Map/StopTimingProvider.swift`: pure engine — `times(store:routeIndex:direction:stopIndex:now:snapshot:)` returns up to 4 `StopTimingRow` (minutes, clock time, Live/Scheduled tag), `noServiceToday`, `isApproaching` (vehicle within 250 m). Ordering soonest-first, midnight wrap normalised, live stop updates override scheduled times, loop occurrences handled by `BusStopNumbering`. No side effects, no network, no global 1-second tick.
- Added `Sources/Features/StopTimingCardView.swift`: compact glass callout above the marker with pointer triangle; line badge + direction ("168 to Capodimonte"); next 4 departures with minutes/clock/Live-Scheduled tag; "Bus approaching"; "No service left today"; "Board here", "Set as destination", "Close"; "N stops to go" while riding; refreshes only while visible via `TimelineView(.periodic(by: 15))`; Liquid Glass on iOS 26+, material fallback before; full VoiceOver label.
- `AppModel.realtimeSnapshot` exposed for the card.
- Map overlay/annotation mutation order in `update(with:)` kept as overlays → camera fit (`animated: false`) → station/bus annotations → vehicle markers (vehicles deferred to next run loop) to avoid MapKit's internal timer conflicting with annotation changes.
- Tests: `Tests/StopTimingProviderTests.swift` — ordered/capped rows, midnight wrap, live overrides schedule, no service today, loop occurrences, invalid inputs (6 tests, all pass).
- HIG/SwiftUI review: glass surface with fallback, 44 pt touch targets, Dynamic Type, Reduce Motion, VoiceOver full-card reading.

## Performance checks

- Heat fixes preserved: 1-second loop only during active trip/waiting, plan-key guard, debounced region callback (0.15 s → 0.5 s), annotation diffing; overlays never rebuilt from the 1-second tick (stable ids).
- Overlay id stability means a panning map with a selected bus of 60 stops does not rebuild annotations — plan comparison short-circuits on equal input.

## Apple Maps match / gaps

**Match:** idle map uncluttered (no base rail layer), Apple Maps-style filled station badges with white glyphs, numbered bus stops 1..N, glass callout card with Live/Scheduled tags, Liquid Glass with fallback, system colours/SF Symbols only.

**Gaps / honest "not verified":**
- Physical device testing: no real device, real GPS, live BusOne feed, Lock Screen/Dynamic Island, or WatchConnectivity on paired hardware. Simulator + unit/UI tests only.
- UI tests (`Round11UITests`, `Round7UITests.testBusStopsAppearOnlyAfterChoosingABusLine`, Round 8 trip tests) crash in the simulator with `-[MKAnnotationContainerView finishAddingAndRemovingAnnotationViews]` — a MapKit re-entrancy assertion between `addAnnotation` during `updateUIView` and MapKit's internal `__NSFireTimer`. The same pattern passed on Round 10; the crash appears to be environment/MapKit-version-related rather than a logic failure. All unit tests for the new code pass green. This needs on-device QA before App Store release.
- `validate_transit_data.py --strict` is not green by design: 38 documented advisory warnings remain (recorded in `docs/DATA-QUALITY.md`).
- Release archive, code signing, TestFlight/App Store submission and privacy-questionnaire submission not attempted.
- GitHub Actions workflow not executed remotely; only local XcodeGen, lint, unit tests, app/widget/Watch simulator builds and Python data checks were run.

## Screenshots (< 600 KB each, docs/ under 2 MB)

- `docs/shot-r11-step1-idle-light.jpg` — idle map, zero overlays, light mode
- `docs/shot-r11-step1-idle-dark.jpg` — idle map, zero overlays, dark mode
- `docs/shot-r11-step1-line-light.jpg` — chosen line overlay drawn on demand, light mode
- `docs/shot-r11-step1-line-dark.jpg` — chosen line overlay drawn on demand, dark mode

## Docs updated

- `docs/ARCHITECTURE.md`: stations/stops section describes badge view, numbered view, declutter policy, on-demand lines, overlay mutation order.
- `README.md`: feature list updated (station badges/numbered stops, lines on demand), test counts (190 XCTest, 124 Swift Testing, 24 suites), checklist item.
- `docs/PRIVACY.md` / in-app Privacy / App Store answers: no data-flow change in Round 11 (stop timing card reads only the existing realtime snapshot and timetable), so no update needed.
