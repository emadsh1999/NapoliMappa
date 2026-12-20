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

> **Erratum (`opencode-refined` branch).** The six JPEGs originally committed in
> `ff9af53` did not show what this table claimed: `r12-step4-callout-light.jpg`
> was the iPhone home screen, `r12-step3-stops-light.jpg` showed a
> destination/journey card rather than numbered stops, and
> `r12-step2-stations-light.jpg` was zoomed so far out that no station badge was
> legible. They were replaced on the `opencode-refined` branch with honest
> captures from the refined build (light and dark, 414 × 900, ~50–65 KB each).

Saved to `docs/reference/` as small JPEGs (all under 70 KB), light and dark:

| Screenshot | Size | Content |
|---|---|---|
| `docs/reference/r12-step2-stations-light.jpg` | ~55 KB | zoomed-in idle map (Museo / Piazza Cavour / Dante) with station badges and labels, light |
| `docs/reference/r12-step2-stations-dark.jpg` | ~60 KB | same view in dark appearance |
| `docs/reference/r12-step3-stops-light.jpg` | ~63 KB | line 151 selected and zoomed on the Depretis/Municipio cluster, numbered stop badge **10**, station badges/labels and the 151 vehicle, stop-timing card hidden, light |
| `docs/reference/r12-step3-stops-dark.jpg` | ~63 KB | same view in dark appearance |
| `docs/reference/r12-step4-callout-light.jpg` | ~52 KB | line 151 selected, glass stop-timing card open (DEPRETIS - LOGGIA DEI PISANI, next departures with Scheduled tags, **Board here** / **Set as destination** / **Close**) below the header and above the bottom sheet, light |
| `docs/reference/r12-step4-callout-dark.jpg` | ~50 KB | same callout in dark appearance |

Capture details: all captured on the iPhone 18 Pro simulator (iOS 27) with
`SKIP_LOCATION=1`, `DEMO_RESET_SAVED_PLACES=1`, `DEMO_RESET_RECENTS=1`; steps 2
and 3 used `DEMO_MAP_CENTER`/`DEMO_MAP_SPAN` (DEBUG-only) to frame the required
area; step 3 and 4 used `DEMO_ROUTE=151`; step 3 used
`DEMO_HIDE_STOP_CARD=1` so the card does not cover the numbered badge. Step 4's
callout opens automatically once the selected stop's marker exists — no tap was
scripted. The numbered badges not visible in step 3 are hidden by MapKit
collision decluttering under the dense station labels, and the bottom sheet
covers the lower half of the map; the screenshot is honestly labelled as one
visible numbered badge, not the whole 1…N sequence.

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

I did not perform pixel measurements from the screenshots (no image-analysis tooling available in this environment), so the sizes above are code-verified rather than measured from the images. The replacement screenshots on `opencode-refined` show station badges and numbers, the numbered stop badge and the stop-timing card rendering visibly in both light and dark mode. The original Round 12 captures were invalid (see the erratum in §2).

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
- `529b611` Round 12: register crash-regression test in Xcode project
- `ff9af53` Round 12: report and reference screenshots (screenshots superseded on `opencode-refined`)
- `24928cc` Round 12: make stop-timing card dismissible and keep it on screen
- `d35dab3` Round 12: sync extracted localizable strings
