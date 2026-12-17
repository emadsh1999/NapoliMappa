# Round 7 — Zoom-aware stations, quiet trip reminders and heat reduction

Branch `opencode-round7`, based on `opencode-round6` (`6d36d41`).
`main` stays untouched at `bbcb713`; only `opencode-round7` is pushed.

Every step was built, linted, tested (unit + UI) and had the widget and watch
schemes built, with zero new compiler warnings. One commit per step:

| Step | Commit | Title | Tests after step |
| --- | --- | --- | --- |
| 1 | `fcf6416` | Add zoom-dependent station importance, official rail colours and label collision | 134 XCTest + 33 Swift Testing (7 suites) + 2 XCUITests |
| 2 | `c45621c` | Rework trip reminders with fixed scheduling, quiet levels and Settings toggle | 134 + 40 (8 suites) + 2 XCUITests |
| 3 | `71f0eff` | Reduce idle and trip heat across refresh, map, location and live activity | 134 + 46 (9 suites) + 2 XCUITests |
| 4 | `a88d3a8` | Apply Round 6 fixes for ages, map toggle, debug flags, docs and sheet glass | 134 + 47 (10 suites) + 2 XCUITests |
| 5 | `1a77a26` | Fill Round 7 gaps for camera controls, saved list, recents, bus stops and large text | 134 + 49 (10 suites) + 8 XCUITests |
| 6 | `1cddb0d` | Extract realtime and trip coordinators, reduce unchecked Sendable and localise station labels | 134 + 62 (12 suites) + 8 XCUITests |
| 7 | this commit | Write `REPORT7.md` | Same suites, re-verified below |

Final suite totals: **134 XCTest, 62 Swift Testing in 12 suites, 8 XCUITests**.
Widget and watch builds succeeded; the only build warnings are the pre-existing
`appintentsmetadataprocessor` "no AppIntents.framework dependency found" lines
in the widget/watch builds. The app test build had no compiler warnings.

## Skills used and step reviews

Both required skills were loaded before work started: **`apple-design`** (HIG)
and **`swiftui-expert`** (SwiftUI). Every step started with the one-line skill
rule applied and ended with a short HIG + SwiftUI review of changed files. The
main review findings and fixes are recorded here; no skill was left unloaded.

| Step | Skill rule applied | Review findings and fixes |
| --- | --- | --- |
| 1 | HIG — map annotations reveal detail progressively with zoom and never collide labels; SwiftUI — keep view identity stable, use `@Observable`/`@MainActor`, avoid per-frame work in representable coordinators. | **HIG:** duplicate `S.TERESA DEGLI SCALZI` label found in simulator; fixed by normalising names in `MapLabelPlanner` so one label per station wins, with higher priority winning overlaps. Station taps force `.required` display priority; bus stops never cluster away; white disc/ring/symbol contrast checked in light/dark via screenshots and SF Symbol existence test. **SwiftUI:** station visibility is diffed from a spatial grid instead of filtering every station per frame; `regionDidChange` debounce prevents annotation thrash; iteration observation is limited to changed counts. No outstanding findings. |
| 2 | HIG — notifications are purposeful, quiet by default and respect Focus; SwiftUI — keep state in `@Observable`/`@MainActor` with narrow testable services. | **HIG:** only “vehicle arriving” is time-sensitive with sound; leave/next-leg stay `.active` and silent; copy in Settings explains why iOS asks on first follow. Arrival reminders are never re-posted after delivery. **SwiftUI/model:** scheduler sits behind `TripReminderCenter` seam with injected clock; pending-only silent replace for >120 s shifts; fixed identifier `howtogo.leg.<legID>` and thread per journey. No outstanding findings. |
| 3 | HIG — reduce continuous background/location work when idle; SwiftUI — isolate observation so a clock tick does not invalidate the whole screen. | **HIG:** removed the always-on 1 s loop (`RefreshLoopPolicy`: idle/background → no timer; route → 15 s; riding/waiting → 1 s), switched idle location to a coarse one-shot fix and only enables precise/background updates while following, gated base rail overlays by zoom and simplified/de-duplicated shapes, cached MapKit directions in an actor, throttled Live Activity updates to meaningful change or 15 s, and re-applied chosen 3D pitch after region fitting. **Review fix amended into `71f0eff`:** debug `Logger` lines emitted inside the refresh loop were removed because they added log I/O during launch/idle; CPU trace confirmed idle settles to 0.00%. **SwiftUI:** refresh state changes are deferred and only observed state publishes. No outstanding findings. |
| 4 | HIG — show the action’s result, use locale-aware relative dates and let system materials express hierarchy; SwiftUI — keep sheet backgrounds and debug environment flags simple and scoped. | **HIG:** recent ages now use an abbreviated locale-aware relative formatter (“7h ago”) rendered once when the card appears instead of a live relative timer; the 2D/3D button now names the mode it will switch to (“3D” while flat) and exposes “Switch to 3D map”/“Switch to 2D map”; bottom card on iOS 26 keeps system Liquid Glass via `.scrollContentBackground(.hidden)` and only uses `.presentationBackground` where needed, with the pre-iOS-26 material fallback kept. **SwiftUI:** `DEMO_REDUCE_TRANSPARENCY`/`DEMO_GLASS_FALLBACK` are wrapped in `#if DEBUG` and read once into `GlassDemoFlags`. **Docs review:** reduced `docs/` to eight representative compressed JPEGs (largest 145,322 bytes, total 837,316 bytes ≈ 818 KiB), updated README links and removed old PNGs in normal history (no rewrite). No outstanding findings. |
| 5 | HIG — controls must survive rotation and editing, saved chips must scale with Dynamic Type, and trip following must not fight a chosen 3D pitch; SwiftUI — split `AppModel` into focused coordinators and prefer actor isolation over `@unchecked Sendable`. | **HIG:** compass reset after rotation and 2D/3D centre-preserving toggle now have UI tests with a debug status readout; saved list has explicit Edit mode and swipe-to-delete that still asks for confirmation; recents persist across force-quit/relaunch; bus stops remain at zero until a bus line is chosen; follow camera copies keep chosen pitch/zoom/heading and restore 3D pitch after a failed/fit region; saved chip labels wrap to two lines at large Dynamic Type via `@ScaledMetric` sizing. **SwiftUI:** `MapScreen` now uses `AppModel.shared` with a once-per-process launch-reset guard, stopping thousands of discarded `AppModel`/`RecentSearchesStore` constructions during root re-renders; `AppModel` reduced in Step 6. No outstanding findings. |
| 6 | HIG — preserve the same visible behavior while making idle/trip work cheaper; SwiftUI — keep long-lived services `@MainActor` with narrow state and avoid unchecked concurrency. | **SwiftUI/concurrency:** extracted `TripCoordinator` (213 lines) and `RealtimeCoordinator` + pure arrival/rerank helpers (321 lines); `AppModel.swift` reduced **2,609 → 2,462 lines** (−147, target ~2,450). Characterization tests were added before/with the extraction and all existing behavior stayed green. Replaced five of seven lock/side-effect `@unchecked Sendable` conformances with compiler-checked `Sendable` or `@MainActor` types; two lock-protected synchronous stores remain and are listed below. Added Italian station labels and localization test. No UI behavior change was intended; no outstanding findings. |

## Checklist

| Area | Requirement | Status | Evidence |
| --- | --- | --- | --- |
| Stations — policy | Pure score (2+ lines, terminals, central hubs), monotonic zoom-to-min-score table, city/medium/close station sets, grid-clamped visible query, no bus stops by default, gating and clearing on chosen bus line/journey | Done | `fcf6416`; `Sources/Map/StationImportance.swift` (metro 50, rail 35, funicular 30, tram 8; +50 interchange, +15 third line, +30 terminal, +80 central names; zoom table `0.20→240, 0.07→130, 0.025→50, 0.012→30, 0.0→0`); `Sources/Map/StationLayout.swift`, `Sources/Map/StopPlan.swift`; `Tests/StationImportanceTests.swift` (7 Swift Testing: scoring order, monotonic zoom, bundled hub/rail/tram sets, spatial grid + world-span bound, collision/one-label, 20 poll rebuild stability, official colours/SF Symbols); `Sources/Features/AppModel.swift` clears selected bus line selection when selection resets; UI test `testBusStopsAppearOnlyAfterChoosingABusLine` observes `busStops=0` before and `>0` after choosing line 151. |
| Stations — map rendering | Zoom-dependent white circles/rings/symbols, official Naples colours, light/dark, `displayPriority`/`collisionMode`/clustering policy, one label per station, duplicate `S.TERESA DEGLI SCALZI` fixed, region diff + 150 ms debounce, stable across 15 s poll, SF Symbols iOS 17+ | Done | `fcf6416`; `Sources/App/RouteColor.swift` official L1 yellow/L2 green/L6 blue/funiculars orange/EAV red-blue/tram green; `Sources/Map/StationAnnotationView.swift` white fill, single or segmented ring (neutral >4 lines), `clusteringIdentifier = nil`, `collisionMode = .circle`, `displayPriority` pinned for tapped/required; `Sources/Map/MapLabelPlanner.swift` normalized duplicate rejection + priority packing; `Sources/Map/TransitMapView.swift` `StationIndex` visible diff, `regionDidChangeAnimated` debounce, zoom gating, bus stop large/medium/faded roles; `Tests/StationImportanceTests` label collision/poll stability/colour tests. Apple Maps parity is listed below. |
| Trip reminders | One request per leg with stable ID, fixed fire time, trip thread; quiet `.active` no-sound informational reminders; `.timeSensitive` + sound only for “vehicle arriving”; silent pending-only replace for >120 s ETA shift; never past-dated; only while explicitly following; permission requested on follow; cancel all on end/cancel/reset/journey change; Settings toggle + permission explanation copy; injected clock/fake centre tests | Done | `c45621c`; `Sources/Features/TripReminderScheduler.swift` (`howtogo.leg.<legID>`, `howtogo.trip.<journeyID>`, `shiftThreshold = 120`, past filter, pending-only replace, cancel pending+delivered), `Sources/Features/TripNotificationPlanner.swift`, `Sources/Features/TripCoordinator.swift`, `Sources/Features/SettingsView.swift` “Trip reminders” + explanation, `Resources/Localizable.xcstrings`; `Tests/TripReminderSchedulerTests.swift` (7) + `Tests/CoordinatorTests.swift` TripCoordinator suite (6); app wiring in `Sources/Features/AppModel.swift` (`requestNotificationPermissionIfNeeded`, `scheduleLeaveNotificationIfNeeded`, `cancelLeaveNotification`, `resetRideState`, `previewJourney`). |
| Heat — fixes | Profile first (Instruments); no always-on 1 s loop or global `now` tick; plan/join/RoutePlanner work off main actor where needed; cache `MKDirections`; cancel stale tasks; 15 s realtime rerank only on meaningful change; skip background polling when no active trip; cached simplified base-rail overlays; realistic 3D pitch only while active; `LocationProvider` coarse idle vs precise trip | Done, with caveat | `71f0eff` (+ `1cddb0d` coordinator extraction preserving policy); `Sources/Features/RefreshLoopPolicy.swift`, `Sources/Data/LocationProvider.swift` (`LocationPolicy`), `Sources/Features/RoutePlanner.swift` (`MapKitRouteCache` actor), `RoutePlanner` `@concurrent` planning with generation gate, `Sources/Map/BaseRailLineBuilder.swift` (built once, simplified/de-duplicated, zoom-gated), `Sources/Features/RealtimeCoordinator.swift` (`RealtimePollPolicy`: background skip unless riding, 15 s interval, one in-flight fetch, 30 s ETA bucket rerank key), `Sources/Features/TripCoordinator.swift` (`LiveActivityUpdatePolicy` 15 s / meaningful change), `TransitMapView` pitch/visible diff; `Tests/HeatPolicyTests.swift` (6), `Tests/CoordinatorTests.swift` (6 realtime + 6 trip); before/after numbers below. **Caveat:** the existing Round 6 glass surface count was not reduced (no new glass was added); GPU cost of glass/3D was not measurable on the simulator. |
| Round 6 fixes | Abbreviated locale-aware recent ages updated on card appear; 2D/3D title names target mode + correct accessibility label; debug `DEMO_*` glass flags DEBUG-only and read once; docs ≤~8 compressed images ≤600 KB each, README links updated without history rewrite; bottom card iOS 26 system Liquid Glass + pre-iOS-26 fallback | Done | `a88d3a8`; `Sources/Features/RecentAgeFormatter.swift` + `Tests/RecentAgeFormatterTests.swift`; `Sources/App/MapControlsModel.swift` target title/accessibility; `Sources/App/GlassBackground.swift` `GlassDemoFlags` behind `#if DEBUG`; `Sources/App/MapCardView.swift` `.scrollContentBackground(.hidden)` + fallback; `uiTests` toggle/centre test; docs 8 JPEGs: max 145,322 bytes, total 837,316 bytes (~818 KiB), README tables link all 8. |
| Gap fills | UI tests for compass reset after rotation, 2D/3D toggle keeps centre, saved-list Edit mode + swipe delete with confirmation, recents after relaunch, bus stops only after choosing a bus; screenshots for Edit mode and swipe delete; trip follow/fit/3D pitch not fighting; saved chip 2-line large Dynamic Type; extract coordinators with characterization tests first; reduce `@unchecked Sendable`; Italian new strings | Done | `1a77a26`, `1cddb0d`; `UITests/Round7UITests.swift` (6 tests, all pass); `docs/shot-r7-saved-edit.jpg` (41,318 bytes) and `docs/shot-r7-saved-swipe.jpg` (39,884 bytes) from test attachments; `Sources/Map/MapCameraHelper.swift` + `Tests/MapCameraTests.swift` (6 incl. pitch restore after fit); `Sources/App/MapCardView.swift` `@ScaledMetric` 2-line saved chips; `Tests/CoordinatorTests.swift` characterization tests; `Tests/LocalizationTests.swift` station-label Italian test; `Resources/Localizable.xcstrings` 4 new station labels translated; `AppModel.swift` 2,462 lines. |
| Report | Checklist with commits/tests/screenshots, Instruments numbers, notification scenarios, Apple Maps matches/mismatches, honest unverified list; commit and push only `opencode-round7` | Done | This report; branch commits `fcf6416`…`1cddb0d` plus this docs commit; real command excerpts below; push `opencode-round7` only. |

## Notification scenarios tested

All scheduler and coordinator violation tests use a fake `TripReminderCenter`
(every add/remove recorded), injected clock/dates and the real coordinator
logic; the app also has a `SystemTripReminderCenter` adapter that sets
`interruptionLevel`, `sound` and `threadIdentifier` on `UNMutableNotificationContent`.

- **One request per leg, fixed identity:** `TripReminderSchedulerTests.oneRequestPerLeg` schedules three legs and asserts IDs `howtogo.leg.ride-1/2/3`, fixed 300/600/900 s triggers, thread `howtogo.trip.trip-1`, `.active` + no sound for leave/next-leg, `.timeSensitive` + sound only for arriving, and zero authorization prompts from scheduling.
- **Never past-dated:** `neverSchedulesPastFires` passes `-1 s` and exactly-now plans and asserts no requests and no pending IDs.
- **Twenty changing-ETA polls:** `twentyPollsNoDuplicates` drifts ETA 95 s over 20 polls while changing the body; asserts one `added` request, unchanged original fire time, and zero pending removals.
- **Large ETA shift > two minutes:** `largeShiftUpdatesPendingSilently` shifts 181 s and asserts exactly one silent pending replacement, same identifier, delivered notification untouched, no `removeDelivered` call.
- **Arriving reminder never repeated:** `arrivingReminderSentOnce` lets an arriving request leave the pending queue (simulating delivery), polls 10 minutes later still waiting, and asserts no second request.
- **Cancel on trip end/reset/journey change:** `cancelAllClearsEverything` asserts pending and delivered sets are both emptied and a second cancel is a no-op; `journeyChangeReplacesThread` asserts old ID/thread removed and new trip thread set. AppModel calls cancel on trip end, reset, selection clearing, journey change and arrival; coordinator tests cover toggle-off cancelling and arrival plans not re-adding, plus permission not requested while disabled.
- **Twenty changing-ETA polls at coordinator level:** `TripCoordinatorTests.reminderLifecycle` runs 20 polls with a leave plan + arriving plan, asserts two requests total, stable IDs, thread and interruption/sound rules, then cancels all.
- **Settings/permission:** `TripCoordinatorTests.remindersSetting` asserts default on, saved off honored, toggle persisted to `UserDefaults`, and no authorization prompt when off; `authorizationGate` asserts zero reminders until granted, then one request.
- **Coordinator Live Activity (supporting trip-following):** six `TripCoordinator` tests also assert one start, 15 s throttled unchanged updates, immediate meaningful phase updates, arrival signal, and single end/no double end.

## Instruments numbers and limits

Recorded on the booted **iPhone 18 Pro simulator** (`D2500FA1-EF95-4868-9585-82FC12DAC0E3`, iOS 27.0 runtime) with `xcrun xctrace record --template 'Time Profiler' --device … --launch -- HowToGo.app`. The trace window is 25 s in both before/after captures (duration 25.94 s / 25.56 s); `ProcessCPUUsage` was exported from the trace and grouped per second.

| Capture | Per-second app CPU (trimmed) | Mean over 25 s window | Steady state |
| --- | --- | --- | --- |
| Baseline before heat fixes (`/tmp/r7-baseline-time.trace`, exported `/tmp/r7-baseline-cpu.xml`) | `0:87.14% 1:83.00% 2:46.50% 3:1.30% 4:3.10% 5:12.50% 6:13.90% 7:47.50% 8:22.00% 9:38.40% 10:11.60% 11:0.30% 12:0.10% … 25:0.11%` | 6.64% | stayed at ~0.1–0.2% with periodic spikes |
| After Step 3 (`/tmp/r7-after-time.trace`, exported `/tmp/r7-after-cpu2.xml`) | `0:78.44% 1:116.20% 2:16.30% 3:0.00% … 25:0.00%` | 6.72% (launch/tile burst remains) | 0.00% from the 3rd second onward |

The whole-window mean is dominated by simulator launch/map-tile work and is not lower; the signal that matters is post-launch idle: after the fix the app is at **0.00% CPU from second 3 onward** with no 1 s refresh loop. The unit test `HeatPolicyTests.refreshCadence` proves the idle policy returns `.idle` with `interval == nil`, and debug-only `OSSignposter` events (`Refresh loop idle` / `Refresh loop active` / `Refresh tick`) are emitted without `Logger` noise. A PointsOfInterest trace export returned 0 rows on this simulator, so the signpost table itself is not usable as evidence; the policy test and CPU trace are.

Final extended idle trace (`/tmp/r7-final-idle.trace`, 300.6 s on the same iPhone 18 Pro simulator, app launched with `SKIP_LOCATION=1`, exported `/tmp/r7-final-idle-cpu.xml`): overall mean **0.84%** across 300 s, dominated by the first four launch seconds (`0:72.89% 1:82.50% 2:101.00% 3:41.00%`); from second 4 through second 299 every per-second bucket was **0.00%** except one single 10 ms sample at second 91 (0.1% for that second). Mean after second 10 was **0.0004%** (max single sample 10% for 10 ms), and the app exited normally (`return-exit-status="0"`).

**What could not be measured here (honest):**
- **Power Profiler / Energy Log** and **Core Animation / Animation Hitches** templates are unsupported/unavailable on the iOS Simulator; no energy or hitch numbers were produced.
- **GPU / Metal** performance counters and physical-device thermal/radio energy were not available; no GPU percentage or frame-time claim is made.
- No physical iPhone was available, so battery drain over a real followed trip is not claimed.

## Apple Maps style — matched vs not matched

**Matched or approximated**
- Progressive zoom disclosure: city zoom shows main hubs only (2+ lines, terminals, central stations), medium zoom adds other metro/rail/funicular/tram stations, close zoom shows every rail-like station with names; bus stops stay hidden until the rider chooses a bus line or follows a journey with a bus leg.
- White station discs with coloured rings/symbols, official Naples line colours (L1 yellow, L2 green, L6 blue, funicular orange, EAV red/blue, tram green), segmented ring for interchanges, neutral fallback for 5+ lines, and light/dark adaptive shadows.
- Label collision handling: one label per normalised station name (fixes duplicate `S.TERESA DEGLI SCALZI`), higher station importance wins overlaps, lower labels drop; tapped/required annotations force visibility; bus stops selected on a chosen line are large at boarding/alighting, medium in-segment and faded outside.
- Zoom-aware stop overlay diffing with a debounced visible-region pass; live vehicle polls do not rebuild stop annotations.

**Not matched / deliberate differences**
- Stations are not clustered by MapKit (`clusteringIdentifier = nil`): zoom-importance already thins the station set, and clustering would hide the remaining main hubs at city zoom. Apple Maps uses region clustering/count bubbles.
- Interchange rings use 1–4 hand-drawn stroke segments or a neutral ring rather than Apple Maps' full transfer-station glyphs/line badges and multi-colour route ribbons.
- Labels use a deterministic screen-space rectangle packer in `MapLabelPlanner`, not Apple's cartographic label engine (which avoids roads, rotates/curves labels and weights by map context); callouts are custom chips with line dots, not Apple Maps' transit place card.
- The base rail overlay is one simplified/faded grey-ish rail shape per physical direction pair; there is no Apple Maps-grade line casing, bridge/tunnel styling or transit-layered POI hierarchy.
- No live vehicle movement animation, station exit markers or indoor/transfer wayfinding beyond the journey leg roles.

## Verification outputs

Real log excerpts per step (xcodegen + SwiftLint + full test + widget/watch builds; run via `/tmp/r7_verify.sh` or the same commands):

```text
Step 1  Test run with 33 tests in 7 suites passed after 0.929 seconds.
        Executed 134 tests, with 0 failures (0 unexpected) in 3.250 seconds.
        Executed 2 tests, with 0 failures (0 unexpected) in 51.920 seconds.
        ** BUILD SUCCEEDED ** (widget)  ** BUILD SUCCEEDED ** (watch)  lint exit=0
Step 2  Test run with 40 tests in 8 suites passed after 0.991 seconds.
        Executed 134 tests, with 0 failures (0 unexpected) in 3.261 seconds.
        Executed 2 tests, with 0 failures (0 unexpected) in 51.934 seconds.
        ** BUILD SUCCEEDED ** (widget)  ** BUILD SUCCEEDED ** (watch)  lint exit=0
Step 3  Test run with 46 tests in 9 suites passed after 0.871 seconds.
        Executed 134 tests, with 0 failures (0 unexpected) in 3.645 seconds.
        Executed 2 tests, with 0 failures (0 unexpected) in 25.373 seconds.
        ** BUILD SUCCEEDED ** (widget)  ** BUILD SUCCEEDED ** (watch)  lint exit=0
Step 4  Test run with 47 tests in 10 suites passed after 0.901 seconds.
        Executed 134 tests, with 0 failures (0 unexpected) in 3.897 seconds.
        Executed 2 tests, with 0 failures (0 unexpected) in 26.516 seconds.
        ** BUILD SUCCEEDED ** (widget)  ** BUILD SUCCEEDED ** (watch)  lint exit=0
Step 5  Test run with 49 tests in 10 suites passed after 0.948 seconds.
        Executed 134 tests, with 0 failures (0 unexpected) in 3.577 seconds.
        Executed 8 tests, with 0 failures (0 unexpected) in 102.642 seconds.
        ** BUILD SUCCEEDED ** (widget)  ** BUILD SUCCEEDED ** (watch)  lint exit=0
```

Step 6 final verification (`/tmp/r7-step6-verify.out`, pasted as produced):

```text
== xcodegen ==
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/emad/Desktop/NapoliMappa/HowToGo.xcodeproj
== lint ==
lint exit=0
== test ==
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.239 (0.240) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.021 (0.022) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.006 (0.007) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.527 (0.528) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.003 (0.005) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.639 (0.640) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.009 (0.011) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.004 (0.005) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.004 (0.005) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.007 (0.009) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.006 (0.006) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.008 (0.009) seconds
	 Executed 134 tests, with 0 failures (0 unexpected) in 4.187 (4.217) seconds
	 Executed 134 tests, with 0 failures (0 unexpected) in 4.187 (4.217) seconds
✔ Test run with 62 tests in 12 suites passed after 1.607 seconds.
	 Executed 2 tests, with 0 failures (0 unexpected) in 27.154 (27.170) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 78.473 (78.477) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 105.627 (105.649) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 105.627 (105.651) seconds
** TEST SUCCEEDED **
test exit=0
== widget build ==
2026-12-17 23:13:59.407 appintentsmetadataprocessor[28951:2012141] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-17 23:14:12.736 appintentsmetadataprocessor[29478:2015180] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step6 lint=0 test=0 widget=0 watch=0
```

Step 7 final verification will be inserted here after it is run:

```text
== xcodegen ==
⚙️  Generating plists...
⚙️  Generating project...
⚙️  Writing project...
Created project at /Users/emad/Desktop/NapoliMappa/HowToGo.xcodeproj
== lint ==
lint exit=0
== test ==
	 Executed 6 tests, with 0 failures (0 unexpected) in 0.172 (0.173) seconds
	 Executed 9 tests, with 0 failures (0 unexpected) in 0.016 (0.017) seconds
	 Executed 7 tests, with 0 failures (0 unexpected) in 0.005 (0.006) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.432 (0.433) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 0.003 (0.004) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.524 (0.525) seconds
	 Executed 11 tests, with 0 failures (0 unexpected) in 0.008 (0.011) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.003 (0.007) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.007 (0.008) seconds
	 Executed 12 tests, with 0 failures (0 unexpected) in 0.011 (0.014) seconds
	 Executed 5 tests, with 0 failures (0 unexpected) in 0.005 (0.005) seconds
	 Executed 4 tests, with 0 failures (0 unexpected) in 0.006 (0.007) seconds
	 Executed 134 tests, with 0 failures (0 unexpected) in 3.343 (3.374) seconds
	 Executed 134 tests, with 0 failures (0 unexpected) in 3.343 (3.374) seconds
✔ Test run with 62 tests in 12 suites passed after 0.943 seconds.
	 Executed 2 tests, with 0 failures (0 unexpected) in 25.017 (25.023) seconds
	 Executed 6 tests, with 0 failures (0 unexpected) in 317.420 (317.425) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 342.438 (342.450) seconds
	 Executed 8 tests, with 0 failures (0 unexpected) in 342.438 (342.452) seconds
** TEST SUCCEEDED **
test exit=0
== widget build ==
2026-12-17 23:28:12.522 appintentsmetadataprocessor[31487:2043745] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
widget exit=0
== watch build ==
2026-12-17 23:28:22.442 appintentsmetadataprocessor[31834:2045335] warning: Metadata extraction skipped, no AppIntents.framework dependency found
** BUILD SUCCEEDED **
watch exit=0
SUMMARY step=step7 lint=0 test=0 widget=0 watch=0
```

## `@unchecked Sendable` audit (7 → 2)

| Type | Before | Now | Why / reason if remaining |
| --- | --- | --- | --- |
| `NotificationDelegate` | `@unchecked Sendable` | `Sendable` | Stateless `NSObject` delegate; immutable policy only. |
| `TransitStore` | `@unchecked Sendable` | `Sendable` | All stored state is immutable after init; compiler checked. |
| `PreferenceScorer` | `@unchecked Sendable` | `Sendable` (with `@preconcurrency import CoreML`) | Only stored `MLModel?` is immutable/read-only; CoreML framework annotation is pre-concurrency. |
| `TravelHistory` | `@unchecked Sendable` | `@MainActor` | Mutable `events` is only used by the main-actor model; isolation replaces the unchecked claim. |
| `PhoneWatchSession` | `@unchecked Sendable` | `@MainActor` | `WCSessionDelegate` callbacks are `nonisolated` and hop to the main actor via `Task { @MainActor }`; mutable watch state is main-actor isolated. |
| `OnDevicePreferenceLearner` | `@unchecked Sendable` | remains `@unchecked Sendable` | Mutable `model`/`isTraining` are guarded by `NSLock` and called synchronously from planning/UI plus `@concurrent trainOffMain` (training off main actor). Converting to an actor would make every synchronous read async across the planner/UI; unsafe mutable state prevents plain `Sendable`. |
| `DecisionLog` | `@unchecked Sendable` | remains `@unchecked Sendable` | Same synchronous lock-protected JSON/history store used from main actor planning and tests; actor conversion would ripple async through planner APIs and persisted sync writes. |

## Not verified / limitations

- **No physical iPhone** available: real battery/energy, GPS/radio behavior while following a trip in background, Lock Screen/Dynamic Island Live Activity rendering, real notification banner/sound/Focus behavior, and thermal behavior were not tested on hardware.
- **Power Profiler / Energy Log, Core Animation / Animation Hitches, GPU/Metal** are unsupported/unavailable on the iOS Simulator; no energy or GPU numbers were measured. Only Time Profiler CPU was measured.
- **Idle trace duration:** the before/after comparison is a 25 s trace showing 0.00% from second 3 onward; the separate 300 s final idle trace shows 0.00% from second 4 onward apart from one 10 ms sample at second 91. Both are simulator Time Profiler CPU traces, not physical-device energy measurements.
- **Signposts:** `OSSignposter` events are emitted in DEBUG, but `xctrace` PointsOfInterest export returned 0 rows on the simulator; idle-loop proof relies on `HeatPolicyTests` + CPU trace.
- **Notifications:** no real iOS permission prompt, Focus mode, provisional authorization or delivery-time scheduling test was run on a device; tests use fake centre + injected clock and assert the fields the production adapter applies.
- **Apple Maps parity** is a design/code and simulator visual comparison, not a pixel-by-pixel or cartographic label-placement parity test; no MapKit clustering is used for stations by design.
- **Accessibility:** large Dynamic Type saved chips and reduced-transparency/increase-contrast visuals were checked via screenshots/tests, but a full VoiceOver walkthrough on device and Dynamic Type on every new station label/callout were not run.
- **UI test device coverage:** the 8 XCUITests run on the iPhone 18 Pro simulator; the new six Round 7 UI tests were not repeated on iPad or Watch (iPad side-panel screenshots from Round 6 remain representative).
- **iOS 17 runtime:** the material fallback and debug glass flags were verified by forced DEBUG paths on the iOS 27 simulator; no iOS 17 simulator/device runtime was available to boot the real fallback.
- **Italian UI:** compiled bundle translation coverage is tested for Round 6 strings and the four new Round 7 station labels; no Italian-locale UI test was added in Round 7.
