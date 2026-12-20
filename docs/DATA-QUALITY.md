# Transit data quality

This document records the Round 8 data-quality audit of `Resources/napoli_transit.json`,
what the fixer changes, and what is deliberately left alone.

All edits are **reproducible**: `Resources/napoli_transit.json` is never hand-edited.
Curated fix decisions live in `Resources/route_overrides.json`; the rerunnable fixer is
`scripts/apply_route_overrides.py` (also called at the end of
`scripts/build_transit_data.py`). `scripts/validate_transit_data.py` audits any bundle
and can be run at any time.

```bash
# Validate the committed bundle (text report; --json for machine-readable output)
python3 scripts/validate_transit_data.py
python3 scripts/validate_transit_data.py --json --strict

# Re-apply the curated fixes (idempotent: a second run is a byte-identical no-op)
python3 scripts/apply_route_overrides.py

# Regression tests (Python validator + fixer)
python3 -m unittest scripts/test_validate_transit_data.py -v
# Swift regressions against the bundled store: Tests/TransitDataQualityTests.swift
```

> **Scope note:** the Round 8 prompt's placeholder for the specific lines the user saw
> drawn wrongly was not filled in, so no line was "confirmed" from that report. The
> validator was written to discover the classes of defect below from the data itself;
> every fix below names the actual line, direction and evidence.

**Current status (Round 10):** `Resources/napoli_transit.json` and
`Resources/route_overrides.json` were not modified. `python3
scripts/validate_transit_data.py` reports `PASS (0 errors, 38 warnings)` and the
18 Python validator/fixer tests pass; the Swift `TransitDataQualityTests` run in
the 190-case XCTest suite. The validator commands above remain the source of
truth if the bundle is rebuilt.

## Validator rules

Each finding prints severity, rule code, route (`shortName`, mode, agency) and direction
when applicable, the issue, the fix, and supporting data. Exit code is `1` on any
**error**; `--strict` also fails on **warnings**. `info` findings are documented exceptions.

| Check | Threshold / rule | Severity |
|---|---|---|
| `duplicate_stop_record` | same normalized name and same coordinate rounded to 4 decimals | error |
| `invalid_stop_reference`, `unserved_stop`, `trip_repeats_stop` | reference integrity | error |
| `trip_missing_shape`, `missing_stop_shape_snap` | `shape_index == -1` on a trip or stop entry | warning |
| `invalid_stop_shape_snap` | stop shape index out of range, backward, or non-negative on a trip with no shape | error |
| `direction_fallback_geometry` | displayed direction has to fall back to the stop polyline | error |
| `direction_missing_geometry`, `too_few_shape_points` | fewer than 10 points, unless a short shuttle | error / exemption |
| `short_shuttle_shape` | ≤ 3 stops and ≤ 500 m (lift/elevator shuttles) | info |
| `shape_teleport` / `sparse_shape_segment` | consecutive segment > 5000 m / > 1000 m on official shapes | error / warning |
| `approximate_shape_coarse_segment` | segment > 250 m on a shape listed in `approximate_shapes` | error |
| `direction_shape_reversed`, `direction_shape_endpoints_mismatch` | shape endpoints vs first/last stop, 250 m allowance | error |
| `stop_far_from_direction_shape` | representative stop > 150 m from the displayed shape | error |
| `variant_stop_off_corridor` | a minority variant trip has a stop > 150 m from the displayed direction shape | warning |
| `direction_rare_variant_representative` | representative pattern has fewer runs than the dominant pattern | error |
| `direction_shapes_identical`, `directions_same_endpoints`, `same_headsign_both_directions` | both directions collapsed to the same geometry/endpoints/headsign | error (short shuttle exempt) |
| `missing_headsign` | trip headsign empty or equal to route short/long name | error |
| `headsign_terminal_mismatch` | headsign does not match the trip's last bundled stop | error |
| `out_of_bbox_headsign` | allowlisted destination outside the map bounding box | info |
| `rail_route_direction_missing` | a rail-like route (metro/rail/funicular/tram) lacks direction 0 or 1 | error |
| `rail_route_missing_station` | configured required station missing as a stop, trip, direction or station-layer member | error |
| `approximate_shape_invalid`, `approximate_shape_unused` | metadata consistency | error |

The validator mirrors the Swift reader (`TransitStore.buildDirections`,
`TransitStore.shapeSlice`) and `StationLayout.stations` grouping (60 m), including
`direction_representatives` and `approximate_shapes`.

## Before / after

Measured by `python3 scripts/validate_transit_data.py` on the pre-fix bundle
(commit `6c78222`) and on the fixed bundle:

| Metric | Before | After |
|---|---:|---:|
| Stops | 2,437 | 2,437 |
| Routes (rail-like) | 122 (19) | 122 (19) |
| Rail stations in station layer | 155 | 158 |
| Directions | 241 | 241 |
| Trips (inactive, mask 0) | 22,921 (0) | 23,042 (121) |
| Shapes | 253 | 275 |
| Approximate shapes / directions relying on fallback polyline | 0 / 20 | 20 / 0 |
| Headsign strings | 29 | 172 |
| **Errors** | **261** | **0** |
| **Warnings** | **177** | **38** |
| Info (documented exceptions) | 17 | 18 |

Error breakdown before → after:

| Rule | Before | After |
|---|---:|---:|
| `direction_fallback_geometry` | 20 | 0 |
| `shape_teleport` | 2 | 0 |
| `duplicate_stop_record` | 3 | 0 |
| `missing_headsign` | 221 | 0 |
| `rail_route_missing_station` | 3 | 0 |
| `direction_rare_variant_representative` | 4 | 0 |
| `too_few_shape_points` | 8 | 0 |

Remaining warnings after (all advisory, documented below): `sparse_shape_segment` 29,
`variant_stop_off_corridor` 9. Remaining info: `short_shuttle_shape` 10,
`out_of_bbox_headsign` 7, `direction_representative_full_coverage` 1.

## Fixes applied by the fixer

Order of operations in `apply_overrides` is deterministic: merge duplicate stops →
import missing station/trips from raw GTFS → normalize headsigns → record direction
representatives → re-snap unassigned stops → rebuild missing shapes.

### 1. Duplicate stop records (3 merges)

Same name in the same 4-decimal coordinate cell (~7–11 m apart); trip references were
remapped and the alias record removed. The fixer raises if a merge would make a trip
visit the same stop twice.

| Alias removed | Canonical kept | Name | Lines affected |
|---|---|---|---|
| `ANM:4959` | `ANM:4942` | COZZOLINO | route 5 both directions |
| `ANM:6224` | `ANM:6220` | S. GIOACCHINO | F4 funicular |
| `ANM:6351` | `ANM:6347` | GARIBALDI | L1 metro |

Other same-name pairs near each other (opposite-direction platforms, different
escalators/platforms at interchanges) were **not** merged; the validator only flags the
same-name + same-4-decimal-cell case as an error.

### 2. Trenitalia Line 2 station completeness (3 stations, 121 trips, 2 shapes)

The bundled L2 directions only had the 9-stop pattern that stops at Campi Flegrei;
Pozzuoli Solfatara, Bagnoli Agnano Terme and Cavalleggeri Aosta were absent from both
directions and from the station layer. The 9-stop trips were the only ones inside the
profile dates, so the longest-trip representative could never show the full line.

`station_completeness` imports every full 12-station trip of route
`TRENITALIA:IT::Line:railTRENITALIA:80083` from `GTFS/trenitalia`:
3 stops, 121 trips (62 direction 0, 59 direction 1) and their 2 raw 14-point shapes
(indices 253, 254). Their day mask is **0** (the service calendar is outside the profiled
dates), so they drive geometry, station-layer membership and full-line display only;
`activeTrips` / `nextRide` / departures still use the existing mask-7 trips.

- L2 now has 12 stations in both directions and 158 rail stations in the station layer.
- Direction representatives: `121-1` uses policy `full_station_coverage` (the 12-stop
  pattern has 59 runs vs the 9-stop dominant pattern's 62). This keeps the full line and
  the three extra stations in the station layer/display. The validator reports it as an
  explicit `info` (`direction_representative_full_coverage`), not a hidden override.
- Displayed L2 direction headsigns: `POZZUOLI SOLFATARA` (dir 0, was truncated at
  `NAPOLI CAMPI FLEGREI`) and `NAPOLI S.GIOVANNI BARRA` (dir 1).

### 3. Headsign normalization (22,349 trips)

All empty or route-name headsigns (ANM metro and some rail/bus trips) were replaced with
the trip's terminal bundled stop. The headsign table grew from 29 to 172 strings and no
trip has an empty or route-name headsign.

7 EAV rail trips keep their real out-of-bounding-box destinations (`Sorrento`,
`Torre Annunziata - Oplonti`, `Aversa`, `Poggiomarino` ×2, `Sarno`, `Baiano`), because
their trips continue past the bundled map box and the terminal bundled stop is only the
last stop inside it. They are listed in
`headsign_normalization.out_of_bbox_headsigns` and reported as `info`.

### 4. Dominant-pattern direction representatives (4 fixes + L2)

`TransitStore` used to draw each direction with its **longest** trip. On four directions
the longest trip is a rare branch/loop variant, so the drawn line did not follow the
stops used by almost all runs. `direction_representatives` now names the representative
trip per direction; the validator checks that the chosen pattern is not rarer than the
dominant one.

| Direction key | Line | Before (longest trip) | After (representative) |
|---|---|---|---|
| `23-0` | 181 dir 0 | 43 stops, 2 runs (`GEMITO - VIRTUALE`) | 29 stops, 137 runs, headsign `SCARLATTI` |
| `50-0` | 175 dir 0 | 57 stops, 6 runs | 40 stops, 82 runs, headsign `BRIN - ATTESTAMENTO` |
| `51-0` | 196 dir 0 | 37 stops, 35 runs (`CARMEN`) | 36 stops, 112 runs, headsign `CALLAS` |
| `56-1` | 201BR dir 1 | 13 stops, 14 runs (`NICOLINI`) | 10 stops, 20 runs, headsign `TANUCCI` |
| `121-1` | L2 dir 1 | (9-stop longest before import) | 12 stops, 59 runs, policy `full_station_coverage` |

Swift change: `TransitStore` decodes `direction_representatives` and
`approximate_shapes` (`RawFile`), and `buildDirections` and `segmentShape` now share the
same `representativeTripsByDirection` lookup. Without that change the JSON override would
be ignored and the app would keep drawing the longest trip.

### 5. Rebuilt EAV rail shapes (20 directions, 10 routes)

All 20 directions of the 10 EAV rail routes (`111`–`120`: lines 1, 1., 2, 4, 5, 5., 6, 8,
9, 9.) had `shape_index = -1` for every trip. Their displayed geometry was a fallback
stop-to-stop polyline (`direction_fallback_geometry` 20), which also produced the two
> 5 km `shape_teleport` errors on route 111.

`rebuild_missing_shapes` rebuilds those directions from their most complete stop pattern,
inserting evenly spaced points so no segment exceeds 150 m. Result: 20 new shapes
(indices 255–274), 10–134 points each, longest segment ≤ 150.4 m, all listed in
`approximate_shapes`. They are **approximate straight-line stop-to-stop connectors**, not
street geometry; they are used for map display and vehicle interpolation and are clearly
labelled as approximate. The validator enforces the ≤ 250 m segment limit for any shape
listed there and exempts them from the official-shape sparse-segment warning.

### 6. Re-snapping stops left at shape index −1 (887 entries, 10 directions)

The builder assigns each stop to the nearest shape **vertex** within 500 m. Sparse
official shapes (1 km+ segments) left stops in the middle of a segment with no vertex
within 500 m, so 887 entries in 10 directions had `shape_index = -1`:

| Route | Line | Direction | Entries / trips | Stop left unsnapped |
|---|---|---:|---:|---|
| 22 | N6 | 0 | 9 | EPOMEO |
| 27 | N5 | 1 | 6 | SECONDIGLIANO - AMATO |
| 53 | 612 | 1 | 138 | EPOMEO |
| 54 | 633 | 1 | 130 | EPOMEO |
| 66 | R5 | 1 | 139 | SECONDIGLIANO - AMATO |
| 68 | S3A | 0 | 4 | EPOMEO |
| 85 | 421 | 1 | 115 | NUOVA POGGIOREALE - BISCARDI |
| 86 | 412 | 1 | 118 | NUOVA POGGIOREALE - BISCARDI |
| 89 | 180 | 1 | 54 | SECONDIGLIANO - AMATO |
| 92 | 169 | 1 | 174 | NUOVA POGGIOREALE - BISCARDI |

`resnap_unassigned_stops` assigns only the missing entries to the nearest vertex inside
their already-snapped monotonic neighbours (max 1,000 m). All 887 are resolved, no entry
is left at −1, and trip order stays nondecreasing for every trip in the bundle. The stops
lie on the drawn polyline (representative stop distance check: 0 stops > 150 m), but the
nearest existing vertex can be up to ~638 m away along the sparse segment. This is a
vertex snap, not a projection split; splitting the official shapes at each stop
projection would be the cleaner long-term fix if those shapes are re-imported.

## Residual findings (not fixed on purpose)

| Finding | Count | Why it is left |
|---|---:|---|
| `sparse_shape_segment` (official shapes > 1000 m between points) | 29 | Real GTFS shape vertices are sparse: L2 full shape (16 segments across both directions, up to 3,529 m — official Trenitalia shape has only 14 points), tram 412/421 (1,325 m), 169 (1,123/1,321 m), N6/612/633/S3A/R5 (1,150 m), N5/180 (1,120 m). Inventing intermediate street points would be fabrication; advisory only. |
| `variant_stop_off_corridor` (minority trips with stops off the displayed shape) | 9 | Branch/loop variants use the other direction-shape pattern while the direction displays its dominant pattern: R7 dir 0 `BAGNOLI - LA PIETRA` 276 m / dir 1 `CIRCUM. CAV. AOSTA` 276 m (11 trips each); 181 dir 0 `GEMITO - VIRTUALE` 1,058 m (2); 460 dir 1 `GARIBALDI - PRINCIPE UMBERTO` 214 m (3); 254 dir 0 `TANUCCI` 214 m (5); 175 dir 0 `BRIN - ATTESTAMENTO` 1,562 m (6); 201BR dir 1 `NICOLINI` 660 m (14); 654 dir 1 `CARLO III` 350 m (2); 204 dir 0 `COSTANTINOPOLI` 158 m (15). Representative stops themselves are within 150 m. |
| `short_shuttle_shape` | 10 | Elevator/lift shuttles on routes 95–99 (ECHIA, ACTON, CHIAIA, SANITA, VENTA): 2 stops, 10–49 m, 2–3 shape points. Legitimately shorter than a normal shape. |
| `out_of_bbox_headsign` | 7 | EAV trips genuinely continuing beyond the map box (listed above). |
| `direction_representative_full_coverage` | 1 | L2 dir 1 12-stop pattern has 59 runs vs 62 for the 9-stop pattern; chosen to keep the three extra stations visible. |
| Inactive imported L2 trips | 121 | Full-length 2027+ calendar is outside the profile dates, so mask 0; used only for geometry/stations, not active departure times. |
| Raw feed gaps outside the profile calendars | — | 1,104 EAV raw stop records and 8 in-box Trenitalia stop records belong to trips outside the profiled service dates; they are not imported because their calendars are inactive. This is a feed-coverage limitation, not a geometry bug. |
| Line 5. (`5.`, route 116) EAV rail shape | 1 | Its official shape has 10 points (both directions) and is not in `approximate_shapes`; it passes the ≥ 10 points threshold but is still coarse. No missing geometry. |

## Validation & regression coverage

- Python: `scripts/test_validate_transit_data.py` — 18 tests over the real bundle and
  override file: expected bundle stats, 241 directions, zero errors, per-line curated
  representatives, L2 12 stations in both directions and the station layer, EAV
  approximate shapes, zero missing/backward snaps, headsign checks, mutation tests that
  reintroduce rare-variant representatives, wrong headsigns, missing snaps/missing trip
  shapes, missing required stations, CLI exit codes and JSON, fixer idempotency
  (byte-identical no-op on the committed bundle), duplicate merge, re-snap, headsign
  normalization and geometry helpers.
- Swift: `Tests/TransitDataQualityTests.swift` — 9 XCTest cases against the bundled
  `TransitStore`: merged aliases removed and canonical records kept; every trip has
  valid unique stops and monotonic in-range shape snaps; no empty/route-name headsigns;
  the four curated dominant-pattern representatives and their `segmentShape` agree with
  the displayed direction; L2 has 12 named stations in both directions and in
  `StationIndex.stations`; all 20 approximate EAV rail shapes are ≤ 160 m segments and
  ≥ 10 points; approximate-shape trips stay monotonic and inside their shape.
