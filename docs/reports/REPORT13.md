# Round 13 — Final-build refinement (`opencode-refined`)

**Branch:** `opencode-refined` (from `opencode-round12` at `d35dab3`). `main`
is untouched.

Goal: make the project ready for the user's final build without changing the
product's behaviour or data flow — fix real defects found while checking the
code with the SwiftUI and accessibility skills, complete Italian and VoiceOver
coverage, add the App Store privacy manifest, replace misleading reference
screenshots, and verify the whole project (including a Release build).

## 1. Stop-timing card on-screen bug (real defect)

Round 12's stop-timing card was effectively **rendered at the map's top-left
corner** (`x = 0`, overlapping the floating header and hiding its **Close**
button), regardless of the marker position:

- `showStopCard` added the `UIHostingController` view with
  `translatesAutoresizingMaskIntoConstraints = false` and then positioned it by
  setting `view.frame` — with no constraints, Auto Layout reset the frame to
  `(0, 0, 300, 365)` on the next pass.
- The hosting view also inherited the map's 62 pt top safe area, shifting its
  content down inside that frame (the hosting controller's subview began at
  `y = 62`).
- The card was only reconciled inside `update(with:)`. On launch MapKit has no
  usable region yet (`busStopAnnotations` is empty), so the card's visibility
  depended on a later incidental SwiftUI update; with the new layout wrapper it
  disappeared entirely.

Fix in `Sources/Map/TransitMapView.swift` and `Sources/App/MapScreen.swift`:

- The card view is now added with four explicit Auto Layout constraints
  (leading, top, width, height) to the map; `repositionStopCard` updates their
  constants, so the frame is authoritative.
- `host.safeAreaRegions = []` stops the hosting controller from inheriting the
  map's safe area.
- `syncStopCard(with:)` is called both from `update(with:)` and at the end of
  `updateVisibleStopAnnotations()` (after the visible-region diff), so an
  automatically selected stop opens its card as soon as its marker exists. If
  the marker scrolls out of the viewport the card hides and returns when it
  re-enters; a stop that leaves the active plan or a cleared selection hides
  it.
- Positioning keeps the card between the floating header controls
  (`window.safeAreaInsets.top + 60`) and the top of the compact bottom sheet.
  `MapScreen` passes the sheet's current detent height as `cardBottomInset`
  (150 pt / half height / 86 % for the large detent; 0 for the iPad side
  sheet). `hideStopCard` now also removes the card view from the map and
  deactivates its constraints.
- Verified on the iPhone 18 Pro simulator: with `DEMO_ROUTE=151` the card opens
  below the header (Close visible) and above the sheet in both light and dark
  mode; the dark card shows its pointer triangle.

## 2. Station labels no longer hide their own badge

`StopLabelAnnotation` gains the label's vertical offset below the badge
(28/34/40 pt circle + 4 pt gap). Both the collision rect and the
`StopLabelView.centerOffset` are derived from it, so a name label can never
overlap and suppress the marker it belongs to. Station and bus-stop badges keep
at least `.defaultHigh` display priority (interchange/selected/tapped stay
`.required`).

Honest limitation: with the bottom sheet open at the medium detent on a phone,
the sheet covers the lower half of the map, and MapKit still declutters
colliding labels near dense interchanges. The reference screenshots show what
is actually visible (see §6).

## 3. Privacy manifest for App Store submission

- Added `Resources/PrivacyInfo.xcprivacy`: `NSPrivacyTracking = false`, no
  tracking domains, no collected data types, and only
  `NSPrivacyAccessedAPICategoryUserDefaults` with reason `CA92.1`.
- `project.yml` includes it in the app target (via `Resources`) and explicitly
  in `HowToGoWidgets`. The watch target uses no App Group/UserDefaults or other
  required-reason APIs and needs no manifest.
- Added `Tests/PrivacyManifestTests.swift` (2 Swift Testing tests) that load
  the manifest from the built app bundle and assert the tracking/collection
  flags stay off and the UserDefaults reason stays `CA92.1`.
- `docs/PRIVACY.md` documents the manifest and keeps the data-flow statement
  unchanged (no new network request, storage or identifier).

## 4. Italian localisation

`Resources/Localizable.xcstrings` now has Italian translations for the ten
Round 11/12 strings that previously had none: `%lld stops to go`,
`Board here`, `Bus approaching`, `Close stop timing card`, `Live`,
`No service left today`, `No upcoming departures`, `Scheduled`,
`Set as destination`, and the VoiceOver row format
`%@, in %lld minutes, %@` (positional `%1$@, tra %2$lld minuti, %3$@`).
`LocalizationTests.stopTimingStringsLocalised` compiles the Italian `.lproj`
from the test host and checks every one, including the formatted axis.

## 5. Accessibility and motion

Accessibility Summary (swift-accessibility-skill):

- **Labels:** the stop-timing card's VoiceOver summary (stop name, line heading,
  approaching/no-service state, clock times, Live/Scheduled tags) is now built
  from localised strings instead of hard-coded English.
- **Traits and actions:** itinerary ride-leg rows expose `.isButton`, the hint
  “Track this line” and a default accessibility action that runs the same
  `focusLeg` as the tap gesture. Walk legs are left untouched (the modifiers
  are applied only to ride legs).
- **Reduce Motion:** the map 2D/3D toggle (`MapScreen`) and the Saved-places
  Edit-mode transition (`MapCardView`) now call `withAnimation(nil)` when
  `accessibilityReduceMotion` is on.
- **Decorative/clipped views:** the Round 12 callout-safety guarantee is
  unchanged (`canShowCallout == false` on every clipped annotation view).

Not done: no VoiceOver / Switch Control hardware audit, no Dynamic Type
snapshot pass, no `performAccessibilityAudit` UI test. The accessibility
patterns above are exercised by the existing UI tests and the localisation
test, not by an assistive-technology user session.

## 6. Reference screenshots corrected

The Round 12 reference files were wrong (`r12-step4-callout-light.jpg` was the
iPhone home screen, `r12-step3-stops-light.jpg` showed a destination card, and
`r12-step2-stations-light.jpg` had no legible station badge). They were replaced
in `docs/reference/` with honest captures from this branch:

| File | Size | What it actually shows |
|---|---|---|
| `r12-step2-stations-{light,dark}.jpg` | ~55 / 60 KB | idle map framed on Museo / Piazza Cavour / Dante with station badges + labels in both appearances |
| `r12-step3-stops-{light,dark}.jpg` | ~63 / 63 KB | route 151 selected and framed on the Depretis/Municipio cluster with the card hidden: numbered badge **10**, station badges/labels, boarding marker and the 151 vehicle |
| `r12-step4-callout-{light,dark}.jpg` | ~52 / 50 KB | route 151 with the glass stop-timing card open (DEPRETIS - LOGGIA DEI PISANI, four Scheduled departures, **Board here**, **Set as destination**, **Close**) |

Capture harness additions (DEBUG only, no release effect): `DEMO_MAP_CENTER`
(`lat,lon`), `DEMO_MAP_SPAN` (latitude delta, default `0.02`) and
`DEMO_HIDE_STOP_CARD=1`. `REPORT12.md` carries an erratum with the same facts.
All other JPEGs in `docs/` were recompressed to max 900 px / quality 60, which
brings `docs/` from 2.9 MB to 1.3 MB (target < 2 MB).

## 7. Verification

- `xcodegen generate`: clean.
- `./scripts/lint.sh`: exit 0.
- `xcodebuild test` (Debug, simulator, iPhone 18 Pro / iOS 27): see
  “Test counts” below.
- `xcodebuild build` (Debug, simulator, scheme `HowToGo`): `** BUILD SUCCEEDED **`,
  0 warnings in the build log.
- `HowToGoWidgets` (Debug, simulator): `** BUILD SUCCEEDED **`; the widget
  bundle and the embedded app both contain `PrivacyInfo.xcprivacy`.
- `HowToGoWatch` (Debug, watchOS simulator): `** BUILD SUCCEEDED **`;
  the watch target compiles with no required-reason API use.
- `HowToGo` Release for `generic/platform=iOS`, `CODE_SIGNING_ALLOWED=NO`:
  `** BUILD SUCCEEDED **`. The only compiler warning is pre-existing and not
  introduced by this pass: `All interface orientations must be supported unless
  the app requires full screen` (the plist supports portrait + both landscape
  orientations for an app that also targets iPad). It is left unchanged
  because adding upside-down or requiring full screen is a product decision.
  The `appintentsmetadataprocessor` “Metadata extraction skipped” note appears
  in every target and is also pre-existing.

### Test counts

Full run on the iPhone 18 Pro simulator (`D2500FA1-…`, iOS 27, light
appearance), `xcodebuild … test`:

- XCTest: **191 tests, 0 failures** (includes the new localisation test).
- Swift Testing: **127 tests in 25 suites passed** (includes the two
  `PrivacyManifestTests` and updated `LocalizationTests`).
- XCUITest: **16 tests, 0 failures** (`MapSmokeUITests` 2, `Round11UITests` 2,
  `Round7UITests` 6, `Round8UITests` 6).
- `** TEST SUCCEEDED **`, 0 compiler warnings in the test build log.

Note on flakiness: one earlier full run (simulator in dark appearance after the
screenshot session) failed only
`Round8UITests.testDemoOriginFarFromStopsShowsWalkLegWithMinutesAndStationName`
(the walk row was exposed as a `Button` instead of `StaticText` in the captured
accessibility tree). The test passed immediately when re-run alone and the
second full run above passed all 16 UI tests in light appearance. The failure
was not reproduced in two subsequent runs; it is recorded here as an
intermittent XCUITest accessibility-tree flake, not a product regression (the
walk row is unchanged for walk legs).

## What remains unverified (honest)

- Physical device: no real iPhone/Apple Watch, no real GPS, no live BusOne feed
  on hardware, no Lock Screen / Dynamic Island or WatchConnectivity on paired
  hardware.
- Code signing, archive/export, TestFlight/App Store upload and App Store
  Connect privacy answers were not exercised; the Release build was compiled
  unsigned for a generic device.
- GitHub Actions was not run remotely; the branch is verified locally.
- VoiceOver / Switch Control on device, Reduce Motion visual inspection on
  device and a full Dynamic Type pass were not performed.
- `validate_transit_data.py --strict` was not re-run for this pass; its 38
  documented advisory warnings are unchanged (no data files were modified).
- Screenshot pixel measurements were not performed.
