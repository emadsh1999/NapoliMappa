# Round 17 — Location hardening + tram station timing card (`opencode-round14`)

**Branch:** `opencode-round14` (follow-up to Round 16; `main` untouched at `bbcb713`).

## Problem

Two separate launch-time issues:

1. **Intermittent all-blue map / crashes.** A bad Core Location fix — Null Island `(0, 0)`, NaN, out-of-range, stale, or a cell/Wi-Fi fix far outside Naples — was accepted into `LocationProvider` / `LocationTrackingCoordinator` and handed straight to `TransitMapView`, where it could auto-center the camera onto the open ocean (all-blue map) or be fed into MapKit camera/annotation calls (crash risk).

2. **Tram stations had no timing card.** Tapping a bus stop shows the next departures in `StopTimingCardView`; tapping a tram station dismissed the card. CASANOVA (serving tram lines 421/412/422) and other tram stations needed the same timing frame, scoped to the tram line(s) calling there.

## Fix

### 1. Location plausibility hardening (defense in depth)

- Added `LocationValidation` in `Sources/Data/SharedLocationStore.swift`:
  - `isUsableCoordinate(_:)` — requires finite latitude/longitude, `CLLocationCoordinate2DIsValid`, not near Null Island (≤1 km) and within an 80 km radius of Naples (centre 40.8442°, 14.2585°).
- `LocationPolicy.accepts(_:now:)` now also validates the coordinate plus freshness (`|age| < 90 s`) and finite accuracy `0...100`.
- `LocationProvider.didUpdateLocations` uses `LocationPolicy.accepts` instead of only timestamp/accuracy checks.
- `LocationTrackingCoordinator.handleUpdate` rejects implausible fixes before any state change; `setUserCoordinate` rejects invalid coordinates directly (clears the live fix instead of retaining a bogus point) while keeping the last good position.
- `UserLocationPresentation.displayedCoordinate` / `isSearching` skip unusable fixes so the map never centres on Null Island or the ocean.
- `MapCameraHelper.isValidCoordinate` guards `centeredCamera(at:)` and every MapKit camera/fit call in `TransitMapView` against NaN/±infinity/invalid coordinates.

### 2. Tram station timing card

- `StopTimingProvider` gained `StopTimingTarget`, `StopTimingOption` and `TramStationTimingResolver`: given a station, it resolves every `StationLine` with mode `.tram`, pairs each with a direction and a physical member stop, and places the rider's tracked tram line/direction first (metro, rail and funicular stations return nothing).
- `TransitMapView.Coordinator` now uses `StopKey.station(Int)` for stations and opens the same `StopTimingCardView` for tram stations as for bus stops — station coordinate/name first, tracked line leading, optional line chooser for multi-line stations.
- `AppModel` gained `selectedTramStationIndex` and `chooseStopFromTimingCard(option:stationIndex:setDestination:)`, which switches the tracked line/direction/stop when the rider picks a different tram line, keeps the station card open, sets the destination when requested, and never clears journey state. `dismissStopCard()` clears both `selectedStopIndex` and `selectedTramStationIndex`.
- `StopTimingCardView` accepts an explicit `StopTimingTarget` with per-option route/direction/stop, a station-coordinate-aware stop name, a `Tram approaching` banner vs `Bus approaching`, a per-line chip chooser, a "stops to go" indicator while riding, and 15-second refresh owned by the card itself.

## Scope

- Buses and trams only: metro, rail, funicular and ferry stations do **not** get the card. Rail+tram interchanges (e.g. Garibaldi) show tram lines only.
- Journey scoping (Round 14–16), live vehicle fallback, ride progress, live-bus markers, map fittings and camera follow are unchanged.
- `LiveCapability` remains bus/trolleybus only; trams are schedule-only (`isApproaching` stays false for trams).

## Tests

- `Tests/StopTimingProviderTests.swift`: tram station option resolution for CASANOVA (all tram lines, only tram lines, valid direction/stop membership), preferred tracked line leads, metro stations excluded, rail+tram interchange shows trams only, scheduled tram departure rows, choosing a tram option switches tracked line and keeps the station card open.
- `Tests/UserLocationMarkerTests.swift`: location validation rejects Null Island, London, NaN/±infinity, out-of-range latitude/longitude; `LocationPolicy.accepts` rejects stale/future fixes, negative/500 m/NaN accuracy, Null Island and out-of-area fixes; `displayedCoordinate`/`isSearching` skip bogus fixes; model rejects invalid direct coordinate assignments; `MapCameraHelper.isValidCoordinate` guards invalid points; `SharedLocationStore` rejects bogus fixes and invalidates existing ones.
- `Tests/LocationTrackingCharacterizationTests.swift`: coordinator ignores implausible fixes (no state change, no widget publish) and bogus direct `setUserCoordinate` assignments clear the live fix while retaining the last real position.
- `Tests/LocalizationTests.swift`: covers `"Tram approaching": "Tram in arrivo"`.

## Verification

- Targeted unit run: **TEST SUCCEEDED** — all targeted XCTest/Swift-Testing suites passed, incl. the new location-hardening and tram-card suites.
- `./scripts/lint.sh`: exit 0.
- Full suite run 1: **TEST SUCCEEDED** — 190 XCTest tests, 0 failures; 135 Swift-Testing tests in 27 suites passed; 16 XCUITests, 0 failures.
- Full suite run 2: **TEST SUCCEEDED** — same counts.
- Unsigned Release build (`-configuration Release`, `generic/platform=iOS`, `CODE_SIGNING_ALLOWED=NO`): **BUILD SUCCEEDED**, no compiler warnings.
- Simulator check: launch with a Null Island / far-away demo origin (`SKIP_LOCATION=1` with an out-of-area `DEMO_ORIGIN`) shows no all-blue map and no crash; tapping CASANOVA at 12:00 opens the tram card listing 421/412/422 departures, and **Board here** switches the tracked tram line while keeping the card open.
- Screenshot saved as `docs/shot-r17-tram-card.jpg`; `docs/` stays under 2 MB.

### What remains unverified

- Archive validation against App Store Connect was not possible (no signing credentials); unsigned Release build only.
- Screenshot capture of the tram card in the simulator was planned but not verified against the device appearance.

## Files

- `Sources/Data/SharedLocationStore.swift` — `LocationValidation`, `SharedLocation.isUsable`, persisted-location validation.
- `Sources/Data/LocationProvider.swift` — `LocationPolicy.accepts`, `didUpdateLocations` filter.
- `Sources/Features/LocationTrackingCoordinator.swift` — `handleUpdate`/`setUserCoordinate` rejection.
- `Sources/Map/UserLocationPresentation.swift` — validation-aware `displayedCoordinate`/`isSearching`.
- `Sources/Map/MapCameraHelper.swift` — `isValidCoordinate`, guarded `centeredCamera(at:)`.
- `Sources/Map/TransitMapView.swift` — `StopKey.station`, tram station card, camera/fit/follow guards.
- `Sources/Map/StopTimingProvider.swift` — `StopTimingTarget`, `StopTimingOption`, `TramStationTimingResolver`.
- `Sources/Features/AppModel.swift` — `selectedTramStationIndex`, `chooseStopFromTimingCard`, dismissal clearing both slots.
- `Sources/Features/StopTimingCardView.swift` — explicit target, tram UI, approaching banner, line chooser.
- `Resources/Localizable.xcstrings` — `"Tram approaching"` + Italian (`"Tram in arrivo"`).
- `Tests/StopTimingProviderTests.swift`, `Tests/UserLocationMarkerTests.swift`, `Tests/LocationTrackingCharacterizationTests.swift`, `Tests/LocalizationTests.swift` — new cases.
- `docs/ARCHITECTURE.md` — location validation and tram card sections.
- `docs/reports/REPORT17.md` — this report.
