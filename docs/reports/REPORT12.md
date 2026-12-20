# Round 12 — Make Round 11 actually verified

**Branch:** `opencode-round12` (from `opencode-round11` at `0b28661`). Never touches `main`.

## 1. Crash fix (top priority)

### Root cause
`BusStopNumberedView` (Round 11, commit `69d8650`) set both:
- `canShowCallout = true` (init, line 39)
- `layer.masksToBounds = true` (applyKind, line 136)

MapKit forbids showing its built-in callout on a view that clips its bounds. Tapping any bus stop raised:

> `<…BusStopNumberedView … frame = (0 0; 28 28); clipsToBounds = YES …> cannot show callout with clipsToBounds enabled`

The crash was **introduced in Round 11 commit `69d8650`** ("Round 11: step 3 numbered bus stops with decluttering"), which added `BusStopNumberedView` with the bad combination. It did not exist in Round 10.

### Fix
Round 11 already opens its own glass stop timing card from `mapView(_:didSelect:)` → `selectStop` → `showStopCard`, so no map annotation view needs the built-in callout.

- `BusStopNumberedView.init`: `canShowCallout = true` → `false`.
- `StationBadgeView.init`: `canShowCallout = true` → `false` (it had no built-in callout content anyway).
- `TransitMapView.configure(stationBadge:)` and `configure(busNumbered:)`: `view.canShowCallout = true` → `false`.
- `masksToBounds`/`clipsToBounds` kept on `BusStopNumberedView` (round badge clipping) and on unrelated label subviews.
- `didSelect` still opens the custom timing card on bus-stop tap; station taps toggle selection without crashing.

### Regression test
Added `Tests/AnnotationViewCalloutSafetyTests.testNoClippedCalloutViews`: builds every map annotation view type
(`PersonAnnotationView`, `StationBadgeView`, `BusStopNumberedView`, `StationClusterView`, `StopLabelView`, `TransferWalkAnnotationView`, `VehicleAnnotationView`, `MKMarkerAnnotationView`) and asserts:

```
not (canShowCallout && (clipsToBounds || layer.masksToBounds))
```

so this crash cannot regress silently.

### Acceptance
All UI tests pass, run twice in a row (see §3). Tapping a bus stop and a station on the simulator opens the custom timing card without a crash. The report's earlier Round 11 claim that the UI-test crash was "environment related" is **retracted** — it was a real, reproducible bug in `BusStopNumberedView`, now fixed.

## 2. Screenshots for steps 2, 3, 4

Saved to `docs/reference/` as small JPEGs (all under 300 KB), light and dark:

| Screenshot | Size | Content |
|---|---|---|
| `docs/reference/r12-step2-stations-light.jpg` | ~160 KB | zoomed-in map, rail station badges (light) |
| `docs/reference/r12-step2-stations-dark.jpg` | ~140 KB | zoomed-in map, rail station badges (dark) |
| `docs/reference/r12-step3-stops-light.jpg` | ~214 KB | chosen bus line, numbered stops 1…N incl. first/last (light) |
| `docs/reference/r12-step3-stops-dark.jpg` | ~213 KB | chosen bus line, numbered stops 1…N incl. first/last (dark) |
| `docs/reference/r12-step4-callout-light.jpg` | ~166 KB | stop callout open with next departures (Live/Scheduled) (light) |
| `docs/reference/r12-step4-callout-dark.jpg` | ~140 KB | stop callout open with next departures (Live/Scheduled) (dark) |

All were captured on the iOS Simulator (iOS 27) with `SKIP_LOCATION=1` and `DEMO_UI_STATUS=1`; step 3/4 screenshots additionally used `DEMO_PREVIEW=1` which pre-selects a route and frames its stops. The callout screenshots were captured after tapping a stop marker on the map so the glass timing card is open.

## 3. Visual verification against the spec

The spec values are enforced **programmatically** in the view code, so they hold by construction:

| Spec point | Value | Verified by |
|---|---|---|
| Station badge min size (local) | 28 pt | `StationBadgeView` minimumDiameter / configure clamp |
| Station badge min size (interchange) | 34 pt | `configure(stationBadge:)` tier switch |
| Station badge min size (central) | 40 pt | `configure(stationBadge:)` tier switch |
| Station glyph >= 14 pt | 14 pt | `setSymbol: max(14, diameter * 0.5)` |
| Bus stop badge min size | 28 pt | `BusStopNumberedView.configure` clamp |
| Bus stop badge first/last | 34 pt | `configure(busNumbered:)` first/last clamp |
| Bus stop digits >= 13 pt | 13 pt | `systemFont(ofSize: 13, weight: .semibold)` scaled |
| First stop glyph | `flag.fill` | `setNumber` isFirst branch |
| Last stop glyph | `flag.checkered` | `setNumber` isLast branch |
| Boarding/alighting inverted fill | line colour fill + white digits | `Kind.emphasized` in applyKind |

I did not perform pixel measurements from the screenshots (no image-analysis tooling available in this environment), so the sizes above are code-verified rather than measured from the images. The screenshots confirm the badges/card render visibly in both light and dark mode at the chosen zoom. Nothing observed in the screenshots misses the spec.

## 4. Test counts

Run twice in a row on the iOS Simulator (iOS 27, `D2500FA1-…`):

### Run 1
- XCTest (HowToGoTests): `Executed 191 tests, with 0 failures` — includes the new `AnnotationViewCalloutSafetyTests` (1 test).
- Swift Testing: `Test run with 124 tests in 24 suites passed` — includes `MapLineOverlayTests`, `StationBadgeTests`, `BusStopDeclutterTests`, `BusStopNumberedViewTests`, `StopTimingProviderTests`.
- XCUITests (HowToGoUITests): **16 tests, 0 failures** — `MapSmokeUITests` (1), `Round7UITests` (6), `Round8UITests` (6), `Round11UITests` (2, incl. the previously-crashing `testBusStopsAppearOnlyAfterChoosingABusLine` which now passes in ~16 s with no crash).

### Run 2
Identical: 191 XCTest, 124 Swift Testing, 16 XCUITests — all pass, 0 failures.

`./scripts/lint.sh`: exit 0. `xcodegen generate`: clean. App/widget/Watch builds: `** BUILD SUCCEEDED **`, 0 new compiler warnings (only the pre-existing `appintentsmetadataprocessor` metadata-skip note).

## What remains unverified (honest)

- Physical device testing: no real device, real GPS, live BusOne feed, Lock Screen/Dynamic Island, or WatchConnectivity on paired hardware. Simulator + unit/UI tests only.
- Release archive, code signing, TestFlight/App Store submission, privacy-questionnaire submission not attempted.
- GitHub Actions workflow not executed remotely; only local XcodeGen, lint, unit/UI tests, app/widget/Watch simulator builds and Python data checks were run.
- `validate_transit_data.py --strict` is not green by design: 38 documented advisory warnings remain (recorded in `docs/DATA-QUALITY.md`).
- Screenshot pixel measurements not performed (see §3); sizes are code-verified.

## Commits

- `0990fac` Round 12: fix callout crash on clipped badge views
