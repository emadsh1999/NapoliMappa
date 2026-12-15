# HowToGo — Round 2 report

Branch: `opencode-round2` (created from `opencode-changes` at `a1b90f7`; `main` is never touched).
App target and scheme: `HowToGo`.
Bundle ids: app `com.EmadShakerTamrin.HowToGo`, widgets
`com.EmadShakerTamrin.HowToGo.widgets`, watch
`com.EmadShakerTamrin.HowToGo.watchkitapp`, tests
`com.EmadShakerTamrin.HowToGo.tests`.
App Group: `group.com.emad.howtogo`. URL scheme: `howtogo`.

## Round 2 checklist

Each item is marked only after its step builds, its tests pass and the commit
exists. Step 1 is diagnostic only and makes no app change.

- [x] **Step 1 — Diagnose the data.** Add `scripts/diagnose_data.py` and record
  the findings in this report. Do not change the app. Investigate (a) missing
  Cumana/EAV stations, (b) the reported ANM route 151 geometry, and (c) real
  sources for Naples Metro Line 2.
- [x] **Step 2 — Keep every real served stop.** Regenerate the bundle so every
  stop served by a retained trip is present, and add tests for known stations
  plus nearest-stop lookup within 150 m.
- [x] **Step 3 — Real full-line geometry.** Use the serving trip (and live
  trip) shape, slice monotonically, detect live-shape mismatch, and add
  geometry tests for routes including 151.
- [x] **Step 4 — No fake walking lines.** Add retry/backoff, concurrency limit
  2, a coordinate-pair cache, an approximate dashed style, implausibility and
  sea checks, real MapKit durations, re-validation/re-ranking, and a debug
  fallback counter.
- [x] **Step 5 — Metro Line 2.** Import Line 2 from proper GTFS (or clearly
  marked frequency-based OSM data), support cross-operator transfers, and pass
  the acceptance case Campi Flegrei `40.8279,14.1893` → Centro Storico
  `40.8497,14.2563` through `SensibleRoutePolicy`.
- [x] **Step 6 — Live capability is bus-only.** Use one capability check so
  live vehicles, countdowns, notifications and Live Activities are offered
  only for buses. Add a unit test.
- [x] **Step 7 — Saved places.** Persist `SavedPlace` in App Group
  `group.com.emad.howtogo`; add save/rename/reorder/delete UI, chips, routing
  from saved places, and `howtogo://route?saved=<id>`. Add tests.
- [x] **Step 8 — Widgets.** Add WidgetKit small (map snapshot or nearest saved
  place) and medium (map + up to 3 saved-place buttons) widgets. Show only the
  last-known location, “Updated HH:mm”, a 15–30 minute timeline, and reload on
  save and significant location change.
- [x] **Step 9 — Live Activity.** Add a bus-only ActivityKit lock-screen /
  Dynamic Island Live Activity with `TripPhase`
  (walking/waiting/onBoard/arrived), line colours, stale dates, background
  location only during an active trip, and foreground banners/sounds through
  `UNUserNotificationCenterDelegate.willPresent`.
- [x] **Step 10 — Apple Watch companion.** Add a watchOS SwiftUI companion
  using `WatchConnectivity` for active-trip and saved-places screens,
  route-here messaging and haptics. The watch must not call BusOne.
- [x] **Step 11 — Finish.** Run the full test suite, update `README.md`
  (features, targets, App Group, run instructions, data refresh, attribution,
  free-account limits), and complete this report.

## Environment

- Xcode 27.2, iPhone 18 Pro simulator
  (`D2500FA1-EF95-4868-9585-82FC12DAC0E3`).
- Test command:
  `xcodebuild -project HowToGo.xcodeproj -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1-EF95-4868-9585-82FC12DAC0E3' -derivedDataPath build CODE_SIGNING_ALLOWED=NO test`
- No backend, no APNs; a Live Activity is updated only while iOS lets the app
  run.

## Step 1 — Data diagnosis (diagnostic only)

### What changed

- Added `scripts/diagnose_data.py`. It reads `GTFS/anm`, `GTFS/eav`,
  `GTFS/trenitalia` and `Resources/napoli_transit.json` and reports:
  - all 39 known stations against the raw feeds and the bundle, including the
    nearest bundled stop and its distance;
  - served in-box stops missing from the bundle, with the reason
    (`clipped_out` or `no_service_on_profile_dates`);
  - per-feed direction/shape field gaps;
  - geometry health (missing shapes, backward stop→shape indices, snap
    distance) with a focused route-151 audit;
  - which feed actually contains Naples Metro Line 2;
  - an optional `--live` BusOne trip_id join check.
- Added this report. No app source, resource or project file changed.

Run it with:

```sh
python3 scripts/diagnose_data.py --json /tmp/diagnose.json --markdown /tmp/diagnose.md
```

### Evidence (2026-12-15, fresh feeds)

Bundle before any round-2 change: `2,374` stops, `121` routes, `22,793`
trips, `249` shapes, `service_end 20261231`.

Feed field gaps:

| Feed | Trips | Blank direction | Blank shape | Services active on profile dates | Calendar end |
|---|---:|---:|---:|---:|---|
| ANM | 31,716 | 0 | 0 | 16/55 | 20261231 |
| EAV | 7,540 | 842 | 842 | 24/63 (stale bus schedule) | 20301231 |
| Trenitalia (new download) | 15,717 | 15,717 | 0 | 10,809/11,647 | 20270612 |

The profile dates are Monday `20261214`, Saturday `20261219` and Sunday
`20261220`.

Stop coverage:

- 39 known stations checked.
- After correcting the expected coordinates for Lucrino, Arco Felice,
  Torregaveta and Pozzuoli Solfatara, all 39 exist in the raw feeds (ANM/EAV
  plus the Trenitalia download).
- The pre-Step-2 bundle had 19 exact stops and 34 within 150 m. The western
  Cumana stations sat outside the old box; Pozzuoli Solfatara was not imported.
- ANM and EAV contain no Line 2 station; the Line 2 coordinates come from the
  Trenitalia feed described below.
- 1,121 served stops inside the box never reach the bundle:
  1,104 EAV and 17 Trenitalia. Every one is explained:
  `1,120 no_service_on_profile_dates`, `1 clipped_out`.

#### Missing Cumana/EAV stations

The seven stations the user reported between Fuorigrotta and Gerolomini are
all present in the current bundle with exact ids:

`Fuorigrotta` (`EAV:6803`), `Mostra` (`EAV:6804`), `Edenlandia` (`EAV:6805`),
`Agnano` (`EAV:6806`), `Bagnoli` (`EAV:6808`), `Dazio` (`EAV:6810`),
`Gerolomini` (`EAV:6811`).

The real data defects behind the report are:

1. **EAV rail trips have no `direction_id` and no `shape_id`.** All 842 EAV rail
   trips (Cumana, Circumflegrea, Circumvesuviana) have both fields blank, while
   EAV's 493 shapes belong to bus trips. In the bundle both travel directions
   therefore collapse into direction `0`, and a ride on these lines has no
   street geometry. Sample: `EAV:9` has 85 trips, `{0: 85}`, shape `-1`;
   `EAV:5` has 84 trips, `{0: 84}`, shape `-1`.
2. **Stale EAV bus data.** Only 24 of 63 EAV services run on the three profile
   dates. The 27 services with 2026+ dates are all rail (`opttp2026-2030-*`);
   the bus division (`98_CodUdp:*`) stops in 2025. The builder is right to drop
   those trips, but the source must be reported, not patched with invented
   service dates.
3. **Expected clipping outside the comune.** `Pozzuoli`, `Lucrino`,
   `Arco Felice`, `Torregaveta` (Cumana) and `Pozzuoli Solfatara` (Line 2) lie
   west of the `14.13` box edge. They are intentionally outside the bundle's
   current scope.

#### ANM route 151 geometry

The 151 shape itself is healthy:

| Direction | Stops | Shape points | Backward segments | Max stop→shape snap |
|---|---:|---:|---:|---:|
| 0 (Garibaldi → Giulio Cesare/Tecchio) | 26 | 133 | 0 | 150.5 m |
| 1 (reverse) | 22 | 100 | 0 | 118.5 m |

Bundle: 344 trips, 172 per direction, shapes `173` and `237`.

The general problem is elsewhere: **3,705 trips (7,552 segments) have
non-monotonic stop→shape indices**, so the current `min...max` slice can draw
a backwards loop or the wrong branch. Worst routes include 169 (174/205 trips),
R5 (139/139), 612 (138/138), C31, 147, 128, 633, 412, 421, C21, 191 and 143.
Route 151 must stay an explicit regression test in Step 3 even though its
snapshot is already monotonic.

#### Naples Metro Line 2 sources

Line 2 is **not** in the ANM or EAV feeds. `EAV:302` is a bus route whose name
happens to contain “Linea 2” and is not the metro.

A real GTFS source is available: `deryclem/trenitalia-gtfs` (unofficial GTFS
converted from Trenitalia's official NeTEx on Italy's National Access Point,
license CC BY 4.0). It contains:

- route `IT::Line:railTRENITALIA:80083`, short name `MET`, long name
  `Metropolitano`, type `2` (rail);
- 368 MET trips and proper shapes;
- Line 2 stops within 0.5 m of the expected coordinates:
  `CAVALLEGGERI AOSTA`, `NAPOLI CAMPI FLEGREI`, `NAPOLI MERGELLINA`,
  `PIAZZA AMEDEO`, `NAPOLI MONTESANTO`, `PIAZZA CAVOUR`,
  `NAPOLI PIAZZA GARIBALDI`, `NAPOLI GIANTURCO`, plus `BAGNOLI AGNANO TERME`
  and `POZZUOLI SOLFATARA`;
- service through `20270612`.

The Trenitalia feed also has blank `direction_id` on all trips, so Step 2/3
must derive direction from stop order. Step 5 will import only the Line 2
corridor from the MET route, not the regional continuations to Salerno or
Caserta, and will add the required CC BY 4.0 attribution.

### Verification

- `python3 scripts/diagnose_data.py` completes and writes JSON/Markdown.
- The command was run against feeds downloaded on 2026-12-15 by
  `scripts/fetch_feeds.sh` plus a direct download of the Trenitalia GTFS.
- `scripts/fetch_feeds.sh` does **not** download Trenitalia yet; Step 5 adds it.
- The app is unchanged in this step, so the existing 15 tests remain the
  baseline.

### Unverified / open

- Whether live 151 vehicles report a trip whose live shape differs from the
  schedule; `--live` exists but live data changes continuously and must be
  re-run in Step 3.
- Long-term availability of the unofficial Trenitalia GTFS. The importer must
  keep the last good bundle if the feed disappears, and the README must say so.
- EAV bus staleness is an upstream problem. The app cannot invent 2026 service
  dates; it can only report the feed's coverage.

### Manual steps

None for Step 1. App Groups, Live Activities and the watch target will need
manual Xcode capability/signing work in Steps 7–10, documented there.

## Step 2 — Every real served stop and both directions

### What changed

- `scripts/build_transit_data.py`:
  - Expanded the service box from `(40.78, 14.13, 40.92, 14.42)` to
    `(40.75, 14.03, 40.93, 14.45)`. The old eastern cut at `14.13` silently
    ended the Cumana at Gerolomini and left Pozzuoli, Lucrino, Arco Felice and
    Torregaveta out of the app.
  - Added `derive_trip_directions`. When `direction_id` is blank (all EAV rail
    trips and every Trenitalia trip), each trip is oriented against the
    longest trip on its route by stop order. Both travel directions now exist
    instead of collapsing into direction `0`.
  - Removed the duplicate `representative_dates` definition that shadowed the
    holiday-aware profile-date logic.
- Regenerated `Resources/napoli_transit.json` (`2,428` stops, `121` routes,
  `22,795` trips, `249` shapes, 8.2 MB).
- Added `Tests/TransitDataTests.swift`, which loads the real generated bundle
  (app bundle first, source tree as a CI fallback) and checks:
  - 38 station coordinates have a bundled stop within 150 m;
  - nearest-stop lookup returns that stop for exact stop coordinates;
  - no bundled stop is an orphan without a trip;
  - the Cumana has two directions and keeps Fuorigrotta, Mostra, Edenlandia,
    Agnano, Bagnoli, Dazio and Gerolomini in both;
  - the Phlegraean corridor contains Pozzuoli, Lucrino, Arco Felice,
    Torregaveta and Licola.
- Regenerated `HowToGo.xcodeproj` with XcodeGen.

### Verification

- `python3 scripts/build_transit_data.py` →
  `2,428 stops, 121 routes, 22,795 trips, 249 shapes`.
- `python3 scripts/diagnose_data.py` → 39/39 known stations present in raw
  feeds, 38/39 have a bundled stop within 150 m. The only exception is
  Pozzuoli Solfatara: its Line 2 trips start on 2027-04-11, after the three
  profile dates. Step 5 imports the active Campi Flegrei–Barra corridor.
- EAV `9` (Cumana) now has `{0: 42, 1: 43}` trips, and both directions contain
  the full 15-stop line. `EAV:9.` has `{0: 25, 1: 25}`, `EAV:5` has
  `{0: 43, 1: 43}`, `EAV:1` has `{0: 34, 1: 34}`.
- Full suite: **20 tests, 0 failures** (15 existing + 5 new).
- `xcodebuild ... test` → `** TEST SUCCEEDED **`.

### Why 1,121 raw stops still do not appear

These are not silently dropped stops on a retained line. They belong to EAV bus
trips that have no service on the three profile dates (`1,103`) or to the
17 Trenitalia stops not imported yet. EAV publishes 2026 dates only for its
27 rail services; its bus division still ends in 2025. Adding those records
would put stops in the app that no retained trip serves, which the
`testEveryBundledStopIsServedByAtLeastOneTrip` test forbids. The stale source is
reported instead of being patched with invented dates.

### Unverified

- EAV's upstream bus calendar. Refresh `GTFS/eav` when EAV publishes 2026 bus
  dates; the builder will then keep those stops automatically.
- The Line 2 stations are still not transit stops until Step 5.

## Step 3 — Full-line geometry and live-shape mismatch

### What changed

- `scripts/build_transit_data.py`:
  - Replaced independent nearest-point snapping with a monotonic Viterbi pass
    (`monotonic_shape_indices`). It minimises stop distance plus an index-gap
    penalty, so a shape index can never move backwards along a trip. Stops with
    no shape point within 500 m become `-1` instead of a wrong point.
  - Snapping now runs once per kept trip against the shape of the trip that
    actually serves it, not against an arbitrary shape shared through a cache.
  - Shape assignment happens before the output pass, so stop entries and the
    chosen shape stay aligned.
- `Sources/Data/Transit/TransitStore.swift`:
  - `shapeSlice` keeps the trip's own first/last shape index and rejects a
    slice if any non-negative index decreases. It no longer hides a backward
    snap with `min()`/`max()`.
  - Full-line geometry falls back to the stop polyline when a trip has no
    shape (all EAV rail trips publish a blank `shape_id`). This removes the
    invented straight line without pretending a shape exists.
  - `segmentShape` uses the first/last assigned index and falls back to stops
    on any backward pair.
  - Added `tripShapeMatches(_:coordinate:tolerance:)`: point-to-polyline
    distance against the serving trip's shape, used to detect live vehicles
    that do not belong to their reported trip.
- `Sources/Features/AppModel.swift`:
  - Live vehicles are attached to a scheduled trip only when the route,
    direction and shape all agree. A mismatch keeps the vehicle on the map but
    drops its countdown; DEBUG builds log
    `[RT] shape mismatch: vehicle … is off trip …`.
- `scripts/diagnose_data.py` no longer counts `-1` transitions as backward.

### Verification

- Rebuilt the bundle: `2,428 stops, 121 routes, 22,795 trips, 249 shapes`.
- `scripts/diagnose_data.py`: **0 trips and 0 segments with backward
  stop→shape indices** (Step 1 recorded 3,705 ANM trips / 7,552 segments).
  887 of 423,856 stop entries have no shape point within 500 m; they remain
  `-1` and fall back to stop coordinates.
- Route 151 (`ANM:3941`):
  - direction 0: 26 stops, 133 shape points, 0 backward, max snap 150.5 m;
  - direction 1: 22 stops, 100 shape points, 0 backward, max snap 118.5 m.
- Added `Tests/TransitGeometryTests.swift`:
  - 151 has two distinct directions, >10 shape points, no repeated points, and
    endpoints within 250 m of the terminals;
  - 13 reported ANM routes have monotonic shape indices on every shaped trip;
  - every shaped trip in the bundle is monotonic (10,000+ checked);
  - a vehicle on the 151 shape matches and one 2 km off it does not.
- Full suite: **24 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified

- EAV rail still has no shape in the source feed (blank `shape_id` for 842
  trips), so Cumana/Circumflegrea full-line overlays use the stop polyline.
  Drawing a guessed street path would be invented data; the README and this
  report state the limitation.
- Live-shape mismatch uses a 250 m corridor because BusOne publishes no
  `shape_id`. The logs from real diverted runs are the next evidence to collect.

## Step 4 — Real walking routes only

### What changed

- Added `Sources/Features/WalkingRouter.swift`:
  - `MKDirections` walking requests with three attempts and exponential
    backoff (0.4 s, 1.2 s).
  - An actor gate with **at most two requests in flight**; further requests
    wait instead of stampeding MapKit.
  - A coordinate-pair cache keyed by rounded endpoints, valid for 24 hours and
    storing **successful** routes only, so a failure is retried later.
  - Validation of MapKit results: endpoints within 150 m of the request,
    path length at most three times the straight line plus 400 m, reported
    distance consistent with the polyline, and a plausible travel time
    (between ~2.4 km/h and a generous upper bound).
  - A best-effort sea check using `CLGeocoder` on the middle and quarter points.
  - On failure, only a **short (≤600 m) land connector** may be shown as an
    approximate route. Long or over-water failures return no geometry, so the
    map shows no invented line. DEBUG logs
    `[WALK] approximate fallback #N for … m`.
- `Sources/Features/AppModel.swift`:
  - Walking refinement now calls the router (two at a time), draws real routes,
    and uses `.walking(approximate:)` so fallbacks are visually distinct.
  - Replaces each walk leg's estimate with MapKit's real duration, rebuilds
    `walkMinutes`/`totalMinutes`, then re-ranks the visible offers through
    `TransitJourneyPlanner.rank`.
- `Sources/Models/DirectionsModels.swift`: `WalkingRoute`, walk-duration
  replacement and approximate overlay style.
- `Sources/Map/TransitMapView.swift`: real walking paths are dashed grey;
  approximate connectors are lighter, thinner and much airier (`[1, 10]`).
- Removed the old `MapKitRouteProvider.walkingPath`, whose failure path returned
  the straight line.

### Verification

- Added `Tests/WalkingRouterTests.swift`:
  - a real street-shaped path is accepted;
  - a path more than three times the straight line is rejected;
  - a path that does not reach the destination is rejected;
  - zero and implausibly slow durations are rejected;
  - approximate connectors are marked;
  - a real MapKit duration replaces the estimate and rebuilds the total;
  - an approximate connector does **not** replace the estimate.
- Full suite: **30 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified

- CI has no MapKit directions service, so the network path is covered by the
  plausibility tests rather than a live request. In the simulator, search a
  destination near the port and check that no line crosses the bay; the
  `[WALK]` log shows any fallback.
- `CLGeocoder` is rate-limited. A failed water lookup is treated as land, which
  can let a short coastal connector through; the 600 m cap limits the damage.

## Step 5 — Metro Line 2 and cross-operator transfers

### What changed

- `scripts/build_transit_data.py`:
  - Added a per-feed configuration and a third feed, **TRENITALIA**, from
    `deryclem/trenitalia-gtfs` (CC BY 4.0).
  - Imported only route `IT::Line:railTRENITALIA:80083`, renamed for riders to
    **L2 / Metropolitana Linea 2**, mode `metro`, green `00843D`.
  - Kept the corridor stop set
    `POZZUOLI SOLFATARA … NAPOLI S.GIOVANNI BARRA` and, with
    `require_all_stops`, dropped through trains to Salerno, Caserta and
    Castellammare. A regional train is never relabelled as a metro run.
  - Reused the Step 2 direction derivation for the feed's blank `direction_id`
    and the Step 3 monotonic shape snapping for its shapes.
- `scripts/fetch_feeds.sh`: downloads the Trenitalia feed to
  `GTFS/trenitalia`.
- `README.md`: added the source, the CC BY 4.0 attribution, the corridor
  limitation and removed the old “no Trenitalia integration” statement.
- Cross-operator transfers already existed as short walking edges in
  `RaptorPlanner` (350 m radius, up to 16 neighbours); the imported L2 stops
  make those edges connect EAV/ANM lines to Trenitalia.

### Verification

- Bundle after import: **2,437 stops, 122 routes, 22,921 trips, 253 shapes**
  (`+7 stops, +1 route, +126 trips, +4 shapes`). L2 has **63 trips per
  direction**, all nine active corridor stations, and two directions.
- `python3 scripts/diagnose_data.py` reports all 39 known station coordinates
  in the raw feeds; 38 have a bundled stop within 150 m. L2 fixes the
  Campi Flegrei, Leopardi, Mergellina, Amedeo, Montesanto, Cavour, Garibaldi,
  Gianturco and S. Giovanni Barra records.
- `Tests/Line2AcceptanceTests.swift`:
  - L2 is a metro, agency `TRENITALIA`, with both directions and every active
    corridor station;
  - the acceptance trip (Campi Flegrei `40.8279,14.1893` → Centro Storico
    `40.8497,14.2563`, Wednesday 2026-12-16 10:00) produces an offer
    `EAV 9 (Cumana) + L2`, and an L2 offer connects to a non-Trenitalia
    operator;
  - at least one L2 offer survives a second pass through
    `SensibleRoutePolicy.filter`.
- Full suite: **32 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified / open

- The Trenitalia snapshot schedules the Pozzuoli Solfatara–Campi Flegrei
  segment from **2027-04-11**, after the current profile dates. Those four
  western stations remain in the raw feed but are not served by any active
  trip, so they are not bundled. The diagnostic reports them as
  `no_service_on_profile_dates` / `not_retained` rather than inventing a
  service. Refresh the feed after April 2027.
- The feed is unofficial and can move or disappear. Keeping the last good
  committed bundle is the fallback; the build fails loudly if a required feed
  directory is missing.
- Line 2 is schedule-only: it has no GTFS-Realtime feed and must never call
  BusOne.

## Step 6 — One live-capability check

### What changed

- Added `Sources/Features/LiveCapability.swift`. The rule is now in one place:
  `agency == "ANM"` and mode `bus` or `trolleybus`. Trams, metro, rail,
  funiculars and every EAV/Trenitalia line are schedule-only.
- Replaced every ad-hoc `mode.isRoadTransit && agency == "ANM"` test in
  `AppModel` with `LiveCapability`:
  - realtime polling for the selected line (`refresh`);
  - live vehicles on the selected line (`rebuildVehicles`);
  - live feed status / “LIVE” badge;
  - live arrivals and countdowns (`liveArrivals`);
  - journey vehicle overlays (`appendJourneyVehicles`);
  - leg focus, road-leg ordering and live-bus selection;
  - re-pricing of single-ride journeys;
  - ride mode (`canFollowLiveBus`);
  - local leave/arrival notifications.
- Removed `TransitJourney.liveBusRide`, whose unchecked “first road leg” rule
  could classify an EAV rail or Line 2 leg as live. `AppModel.liveBusRide(for:)`
  now returns a capability-checked leg.
- Step 9's Live Activity will use the same check when it is added.

### Verification

- `Tests/LiveCapabilityTests.swift`:
  - ANM bus and trolleybus are live;
  - ANM metro, rail, tram and funicular are not;
  - EAV and Trenitalia buses/rail are not;
  - bundled L2 route and an L2-only journey are not live;
  - a bundled ANM bus route is live.
- Full suite: **37 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified

- The feed was empty when checked, so this step proves the capability logic,
  not that a specific ANM trolleybus is currently reporting. The bus/trolleybus
  split can be tightened if BusOne later documents which vehicle types it
  publishes.

## Step 7 — Saved places, App Group and `howtogo://` links

### What changed

- Added `Sources/Models/SavedPlace.swift`:
  - `SavedPlace` is `Codable`/`Sendable` and stores a display name, optional
    subtitle, latitude/longitude and the stable GTFS `stopID`.
  - Stop array indexes are never persisted: `routePlace(in:)` resolves the
    current index from the GTFS id, and a stale id falls back to the saved
    coordinate instead of losing the place.
  - `SavedPlaceLink` parses `howtogo://route?saved=<id>` (host or `/route`
    path) and builds the same URL.
- Added `Sources/Data/SavedPlacesStore.swift`:
  - JSON persistence in App Group `group.com.emad.howtogo`, key
    `saved_places_v1`.
  - add with duplicate protection (same stop id or within 20 m), rename,
    reorder and delete; `reload()` for a shared-store refresh.
  - If the App Group entitlement is unavailable (unsigned simulator build),
    storage falls back to the app's own defaults so the app still works.
- Added `Support/HowToGo.entitlements` with
  `com.apple.security.application-groups = group.com.emad.howtogo` and set
  `CODE_SIGN_ENTITLEMENTS` in `project.yml`.
- Added `CFBundleURLTypes` for scheme `howtogo` in `project.yml`; XcodeGen
  generated it into `Support/Info.plist`.
- `AppModel` now mirrors the store into `@Published savedPlaces` and exposes
  save/toggle/rename/delete/reorder, `route(to:)`, and `handleDeepLink(_:)`.
  Routing goes through the existing `setDestination` flow, so transit, car,
  walk and bike all work from a saved place.
- Added `Sources/Features/SavedPlacesView.swift`:
  - bookmark buttons on the searched-place and destination cards;
  - horizontal saved-place chips on the empty map card;
  - a saved-places sheet with tap-to-route, swipe-to-delete, Edit-mode
    reordering and a rename alert.
- `MapScreen` opens the saved-places sheet from a header bookmark button and
  handles incoming URLs with `.onOpenURL`.

### Verification

- `Tests/SavedPlacesTests.swift`:
  - App Group id and storage key are the documented ones;
  - add is idempotent, rename trims whitespace, reorder and delete work;
  - a second store instance reads the persisted list and order;
  - a saved stop resolves the current fixture index and keeps the saved name;
  - a stale stop id falls back to coordinates with no stop index;
  - deep-link round trip works for both `howtogo://route?saved=…` and
    `howtogo:///route?saved=…`, and rejects wrong schemes/hosts/missing ids.
- Full suite: **42 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified / manual signing

- The App Group entitlement is declared, but this machine signs simulator
  builds with `CODE_SIGNING_ALLOWED=NO`. Opening the shared container between
  the app and a widget/watch target needs a signed build with the App Group
  enabled in the Apple developer portal; the fallback defaults keep the app
  usable either way.
- The URL scheme was checked in the generated Info.plist and by the parser
  tests. A simulator `simctl openurl` check is part of the final Step 11 pass.

## Step 8 — WidgetKit small and medium widgets

### What changed

- Added the `HowToGoWidgets` app-extension target
  (`com.EmadShakerTamrin.HowToGo.widgets`) with its own App Group entitlement and
  WidgetKit `NSExtension`.
- Added `WidgetExtension/HowToGoWidgets.swift`:
  - **Small**: MapKit snapshot centered on the shared last-known location,
    with the nearest saved place, or the first saved place when there is no
    location yet; linked to that place with `howtogo://route?saved=<id>`.
  - **Medium**: the same map with up to three saved-place `Link` buttons, each
    deep-linking into route planning.
  - Both show **“Updated HH:mm”** from the last-known fix, or “No location yet”
    instead of pretending a new fix exists.
  - Timeline policy `.after(now + 20 min)`, inside the requested 15–30 minute
    window.
- Added `Sources/Models/SavedPlaceStorage.swift` (shared JSON store) and
  `Sources/Data/SharedLocationStore.swift`:
  - stores only a last-known coordinate and its timestamp in the App Group;
  - reports a significant move when the rider moves at least 100 m;
  - exposes `timelineMinutes = 20` and widget kind.
- Split the app-only `RoutePlace` bridge into
  `Sources/Models/SavedPlace+Routing.swift`, so the widget target compiles only
  the lightweight saved-place model instead of the transit store.
- `AppModel` writes each location update to the shared store and calls
  `WidgetCenter.reloadTimelines` on a save, delete, rename or reorder and after
  a significant move.
- `LocationProvider` starts Core Location’s significant-change monitoring when
  available, in addition to normal updates. It is best effort under
  when-in-use authorization.
- The widget target includes only `WidgetExtension`, `SavedPlace`,
  `SavedPlaceStorage` and `SharedLocationStore`; it has no BusOne/ANM client and
  makes no realtime request.

### Verification

- `xcodebuild … test` builds and embeds
  `HowToGo.app/PlugIns/HowToGoWidgets.appex`.
- The built extension Info.plist contains
  `NSExtensionPointIdentifier = com.apple.widgetkit-extension` and bundle id
  `com.EmadShakerTamrin.HowToGo.widgets`.
- `Tests/WidgetDataTests.swift`:
  - shared saved-place JSON round trip;
  - last-known location writes its coordinate and timestamp;
  - a move under 100 m does not trigger a reload, a larger move does;
  - nearest-place selection follows the last-known location and is nil without
    one;
  - the timeline interval is between 15 and 30 minutes.
- Full suite: **46 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified / manual signing

- Adding the widget from the Home Screen gallery and seeing its MapKit snapshot
  needs a signed install with the App Group enabled in the developer portal.
  The widget target builds and embeds, but the simulator test host runs with
  `CODE_SIGNING_ALLOWED=NO`, so cross-process App Group reads are not proven
  here.
- The MapKit snapshot needs network access to Apple’s map service. When it
  fails the widget falls back to a gradient; saved-place links and the
  “Updated” text still render.
- Significant-change monitoring in the background additionally needs the
  matching always-authorization, which this app does not request. While the app
  is running, the 100 m threshold still refreshes the widget.

## Step 9 — Bus-only Live Activity

### What changed

- Added `Sources/Models/TripActivityAttributes.swift` (shared with the widget
  extension):
  - `TripPhase` with `walking`, `waiting`, `onBoard`, `arrived`, titles and SF
    Symbols;
  - `ContentState` carrying route, headsign, line colour, stops, times, live
    flags, stop counts, message and update time.
- Added `Sources/Features/TripActivityBuilder.swift`:
  - returns `nil` unless the journey has a live ANM bus leg, so metro,
    funicular, EAV and Trenitalia Line 2 can never start an activity;
  - derives the four phases from the first ride, the walk before it, the ride
    window and the final walk;
  - builds the content state and a `staleDate` that is always in the future
    and at least ten minutes after the scheduled arrival.
- Added `Sources/Features/TripLiveActivityController.swift`:
  - requests, updates and ends `Activity<TripActivityAttributes>`;
  - refuses to start when `ActivityAuthorizationInfo().areActivitiesEnabled`
    is false;
  - replaces an activity left by a previous app process instead of stacking
    lock-screen cards.
- Added `WidgetExtension/TripLiveActivityWidget.swift` in the existing widget
  extension:
  - lock-screen card with line-colour badge, phase, message, boarding and
    alighting stops, time window, LIVE/STALE marker and “Updated HH:mm”;
  - Dynamic Island compact, minimal and expanded presentations;
  - falls back to the app's green when a route publishes white (unreadable as
    a white pill with white text).
- `AppModel`:
  - starts the activity when “Follow bus” starts and ends it on stop, new
    selection, lost vehicle or reset;
  - refreshes it after every 15 s refresh/realtime cycle;
  - keeps the arrival card visible but stops background location once the
    phase reaches `arrived`;
  - enables background location only while `isRiding` is true.
- `LocationProvider` now starts Core Location significant-change monitoring
  only inside `beginTripTracking()` and stops it in `endTripTracking()`; it
  waits for a permission grant before enabling background tracking.
- Added `Sources/App/NotificationDelegate.swift` and installed it in
  `HowToGoApp`; `willPresent` returns `.banner`, `.sound` and `.list`.
- `project.yml`/Info.plist now declare `NSSupportsLiveActivities`,
  `NSSupportsLiveActivitiesFrequentUpdates = false` and `UIBackgroundModes =
  location`.

### Verification

- Built extension contains `TripLiveActivityWidget.swift` and the shared
  activity attributes; the app Info.plist has the Live Activity and background
  mode keys.
- `Tests/TripActivityTests.swift`:
  - all four phases at representative times, including the final walk after
    alighting;
  - the state carries route, colour, stops and “Get off in 3 stops”;
  - a fixture journey with a non-ANM route and a bundled L2 metro journey both
    return no activity attributes;
  - a bundled ANM live-bus route returns attributes;
  - stale date is future-dated and at least the arrival time;
  - foreground notification options contain banner and sound.
- Full suite: **51 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified / manual signing

- ActivityKit needs a signed device or simulator install with Live Activities
  enabled; this run uses `CODE_SIGNING_ALLOWED=NO`, so the lock-screen and
  Dynamic Island layouts are compiled but not visually checked.
- There is no APNs/backend. Updates happen only while iOS keeps the app running
  (foreground timer, live-feed refresh or background location during a trip).
  When the app is suspended the `staleDate` lets the system mark the card as
  stale.
- Full background location needs the matching always-authorization; the app
  requests when-in-use, so background updates are best effort. The app never
  enables background location outside an active ride.
- The widget extension and app share `TripActivityAttributes` as source files
  in both targets, matching Apple's standard Live Activity target layout.

## Step 10 — Apple Watch companion

### What changed

- Added a watchOS SwiftUI app target, `HowToGoWatch`, with bundle id
  `com.EmadShakerTamrin.HowToGo.watchkitapp`, display name `HowToGo` and Info.plist keys
  `WKApplication` and `WKCompanionAppBundleIdentifier = com.EmadShakerTamrin.HowToGo`.
  XcodeGen embeds the built app into the phone app's `Watch` folder through an
  `Embed Watch Content` phase.
- Added `WatchApp/`:
  - `HowToGoWatchApp.swift` — single-target SwiftUI watch app;
  - `WatchRootView.swift` — Trip and Saved tabs. The Trip tab shows phase, line
    badge and colour, message, boarding/alighting stops, time window, remaining
    stops, LIVE flag, “Updated HH:mm” and phone reachability. The Saved tab
    lists saved places with a **Route here** button and a short status line;
  - `WatchSessionModel.swift` — `WCSessionDelegate` that applies the phone's
    application context and sends route requests.
- Added `Sources/Watch/WatchPayloads.swift`, compiled into both targets:
  `WatchSavedPlace`, `WatchTripSnapshot`, `WatchRouteRequest`, `WatchTripPhase`
  and JSON helpers. It has no `ActivityKit`, GTFS or networking dependency.
- Added `Sources/Watch/PhoneWatchSession.swift` (phone-only):
  - activates `WCSession`, publishes the saved-place list and active trip via
    `updateApplicationContext` and deduplicates identical payloads;
  - handles immediate `sendMessage` requests and queued `transferUserInfo`
    requests when the phone app was closed;
  - passes requests to `AppModel` on the main queue and replies accepted or
    rejected.
- `AppModel`:
  - publishes the saved-place list whenever it changes;
  - builds the watch trip from the same `TripActivityBuilder` payload as the
    Live Activity, so both show the same phase, line, stops and live flag;
  - clears the watch trip when following stops, the vehicle is lost or the
    ride resets;
  - accepts a route request, validates the coordinate range, prefers the
    phone's saved record (stable GTFS stop id) and falls back to the watch
    coordinates if the place was deleted, then runs the normal
    `route(to:)` directions flow.
- Watch haptics: an immediate `.click` when the request is sent, `.success`
  or `.failure` when the phone replies, and `.success` for a queued request.
- The watch target contains only `WatchApp`, `SavedPlace.swift` and
  `WatchPayloads.swift`; `Tests/WatchSyncTests.swift` scans those sources and
  fails if they reference BusOne, the BusOne proxy, `ANMRealtimeClient`,
  `gtfs-rt` or `URLSession`.

### Verification

- `xcodebuild -scheme HowToGo -destination 'platform=iOS Simulator,id=D2500FA1…'
  build` → `** BUILD SUCCEEDED **`; the log shows `HowToGoWatch` compiling for
  `watchsimulator` and
  `HowToGo.app/Watch/HowToGoWatch.app` in the built app.
- `xcodebuild -scheme HowToGoWatch -destination 'platform=watchOS
  Simulator,id=3662207C…' build` → `** BUILD SUCCEEDED **`.
- Installed and launched `com.EmadShakerTamrin.HowToGo.watchkitapp` on the Apple Watch
  Series 12 (46 mm), watchOS 27.2 simulator (PID 24563). The screenshot shows
  the Trip tab's “No active trip” state, the instruction to follow a bus on the
  phone and “iPhone not reachable”, which is the honest state for an unpaired
  watch simulator. Saved as `docs/shot-watch.png`.
- `Tests/WatchSyncTests.swift`:
  - saved places encode and decode in order with names, subtitles and
    coordinates;
  - a Live Activity content state becomes an equal watch snapshot (phase, line
    colour, remaining stops, realtime flag);
  - all four `TripPhase` values map to a watch phase with a title and symbol;
  - a route request round-trips its id and coordinates;
  - watch sources contain no live-data client.
- Full suite: **56 tests, 0 failures**. `xcodebuild … test` →
  `** TEST SUCCEEDED **`.

### Unverified / manual signing

- Pairing a real phone and watch (or a paired pair of simulators) and seeing
  the application context arrive needs a signed install and matching bundle
  ids. The watch app builds, installs and launches, but the empty-state
  screenshot is from an unpaired simulator.
- The route-here reply, queued `transferUserInfo` delivery and haptics need a
  paired device/simulator; they are compiled and unit-tested at the payload
  level, not exercised end to end.
- Free personal-team provisioning may not include the watchOS companion
  capability automatically. The watch app has no App Group entitlement; if
  Xcode asks, enable the WatchKit app/companion relationship for
  `com.EmadShakerTamrin.HowToGo.watchkitapp` and sign both targets with the same team.
- The watch never calls BusOne; it only reads what the phone sends. If the
  phone app has never run, the watch shows an empty state.

## Step 11 — Final verification and documentation

### What changed

- `README.md` now documents:
  - the new watch companion and its route-here flow;
  - current bundle counts (2,437 stops, 122 routes, 22,921 trips, 253 shapes,
    8.2 MB);
  - target names, bundle ids, App Group, URL scheme and the watch's
    `WatchConnectivity` boundary;
  - how to run the phone and watch schemes, the test command, the data refresh
    workflow and attribution;
  - free-account limits for App Groups, Live Activities, watch provisioning,
    background location and BusOne distribution;
  - the updated project layout with `WatchApp/` and `Sources/Watch/`.
- This report records the final suite, install and deep-link evidence, the
  remaining unverified manual checks and the signing steps.

### Verification

- Final full suite: **56 tests, 0 failures**, `xcodebuild … test` →
  `** TEST SUCCEEDED **`. The suite covers:
  - data coverage and known stations (Steps 1–2);
  - route-151 and bundled shape monotonicity (Step 3);
  - walking-router plausibility, duration and fallback (Step 4);
  - the Campi Flegrei → Centro Storico Line 2 acceptance case (Step 5);
  - bus-only live capability and Live Activity payloads (Steps 6 and 9);
  - saved-place storage, stale IDs, deep links (Step 7);
  - widget shared data and timeline window (Step 8);
  - watch payloads and the no-live-client guard (Step 10);
  - holiday profiles, freshness and the sensible-route policy.
- Final app build installs on the iPhone 18 Pro simulator. The installed bundle
  contains `Watch/HowToGoWatch.app` with id `com.EmadShakerTamrin.HowToGo.watchkitapp` and
  `PlugIns/HowToGoWidgets.appex` with id `com.EmadShakerTamrin.HowToGo.widgets`.
- Watch scheme build: `xcodebuild -scheme HowToGoWatch -destination
  'platform=watchOS Simulator,id=3662207C…' build` → `** BUILD SUCCEEDED **`.
- The watch app was installed and launched on the watchOS 27.2 simulator; the
  Trip tab renders its empty state and the phone-reachability line
  (`docs/shot-watch.png`).
- `simctl openurl booted 'howtogo://route?saved=unknown-place'` reached iOS's
  “Open in HowToGo?” confirmation (`docs/shot-deeplink.png`). This proves the
  scheme and URL registration; the headless simulator has no tap input, so the
  final sheet was not completed in this run. The deep-link parser, unknown-place
  fallback and storage round trip are covered by `SavedPlacesTests`.
- Bundle metadata was re-read from `Resources/napoli_transit.json`:
  `2,437` stops, `122` routes, `22,921` trips, `253` shapes, `8.21` MiB,
  generated `2026-12-14T23:16:43Z`, service end `20261231`.

### Unverified items

- Visual lock-screen/Dynamic Island layout, Live Activity start/update/end and
  foreground banner presentation need a signed device/simulator with Live
  Activities enabled. The code builds and the payload logic is tested, but the
  system presentation is not proven here.
- Real phone↔watch pairing, context delivery, route-here replies and haptics
  need both apps signed with the same team and paired devices/simulators.
- Widget App Group reads, the widget gallery, MapKit snapshots and 20-minute
  timeline reloads need a signed install; the target builds, embeds and is
  unit-tested.
- MapKit walking routes and live BusOne positions depend on network access; the
  live feed was empty during this work, so no vehicle was invented or shown.
- The EAV rail feed still has blank `shape_id` values and the EAV bus calendar
  still stops in 2025 upstream; Line 2's Pozzuoli Solfatara–Campi Flegrei
  segment starts on 2027-04-11, after the current profile dates.

### Manual Xcode / signing steps

1. Open `HowToGo.xcodeproj`, select the `HowToGo` target → Signing &
   Capabilities and choose your team. The project is pinned to
   `com.EmadShakerTamrin.HowToGo`; the widget, watch and test targets keep the
   required `.widgets`, `.watchkitapp` and `.tests` suffixes.
2. Add the App Group `group.com.emad.howtogo` to both `HowToGo` and
   `HowToGoWidgets` in the developer portal, and check the same group in both
   targets' entitlements.
3. Enable **Live Activities** for `com.EmadShakerTamrin.HowToGo` (the app declares
   `NSSupportsLiveActivities`; no push type is used).
4. Select `HowToGoWatch` → Signing & Capabilities, choose the same team, and
   keep `com.EmadShakerTamrin.HowToGo.watchkitapp` as the companion of
   `com.EmadShakerTamrin.HowToGo`. Use a paired watch or paired simulators to test.
5. On a device, grant When-In-Use location. Background location is enabled only
   while a bus trip is followed and requires the matching authorization.
6. Run `xcodegen generate` after changing `project.yml` or adding source files.
7. No backend, APNs key or server URL is required. Live Activity updates stop
   when iOS suspends the app; the stale date marks the card as old.

## Bundle identifier correction (after Step 11)

At the user's request the app bundle identifier is
`com.EmadShakerTamrin.HowToGo` instead of `com.emad.howtogo`. `project.yml`
now pins the full set so `xcodegen generate` cannot revert it:

- app: `com.EmadShakerTamrin.HowToGo`
- widgets: `com.EmadShakerTamrin.HowToGo.widgets`
- watch: `com.EmadShakerTamrin.HowToGo.watchkitapp`
- tests: `com.EmadShakerTamrin.HowToGo.tests`
- development team: `CX3KTQP74T`

The App Group is deliberately unchanged at `group.com.emad.howtogo` because
the request only covered the bundle identifier. It must be registered in the
developer portal under that name, or changed here if a different group is
preferred.

### Verification

- `xcodegen generate` regenerated the project with the four identifiers and
  the team in every target configuration.
- Full suite after the change: **56 tests, 0 failures** →
  `** TEST SUCCEEDED **`.
- Installed and launched the app on the iPhone 18 Pro simulator with
  `com.EmadShakerTamrin.HowToGo` (PID 32513). The installed bundle contains
  `Watch/HowToGoWatch.app` (`com.EmadShakerTamrin.HowToGo.watchkitapp`) and
  `PlugIns/HowToGoWidgets.appex` (`com.EmadShakerTamrin.HowToGo.widgets`).
- Installed and launched the watch app on the watchOS 27.2 simulator with
  `com.EmadShakerTamrin.HowToGo.watchkitapp` (PID 32627).
- The fresh app install shows the iOS location prompt because the new bundle id
  starts with no location grant; this is expected and not a build failure.

