# Napoli Mappa

An iOS navigation and public-transport app for Naples, built on MapKit — search
any place, compare car, walk, bike and transit, and see live ANM buses on the
route you are about to take. The map uses a little person avatar instead of the
blue location dot, and the avatar gets tired while you wait.

| Transit journey with a live bus | Car directions | Bike directions |
|---|---|---|
| ![Journey](docs/shot-journey.png) | ![Car](docs/shot-car.png) | ![Bike](docs/shot-bike.png) |

| Door-to-door itinerary | Destination search | Place card with Directions |
|---|---|---|
| ![Transit](docs/shot-transit.png) | ![Search](docs/shot-search.png) | ![Place](docs/shot-place.png) |

| Destination offers | Ride mode | Waiting (tired) |
|---|---|---|
| ![Offers](docs/shot-offers.png) | ![Riding](docs/shot-riding.png) | ![Tired](docs/shot-tired.png) |

## What works today

- **Real ANM + EAV data** — 2,374 stops, 121 routes, 22,793 trips (weekday,
  Saturday and Sunday profiles), preprocessed into an 8.1 MB bundle limited to
  the comune di Napoli.
- **Destination search** — type any address, POI or stop in Naples. Results come
  from MapKit's local search biased to Naples; matching stop names from the
  bundled feed are appended as secondary results. Picking a result pins it on
  the map and shows a place card with one **Directions** button, like a normal
  map app.
- **Four travel modes** — car and walking use MapKit directions; bike reuses the
  walking geometry priced at ~15 km/h (MapKit has no cycling profile); transit
  uses the bundled GTFS timetable.
- **Door-to-door transit itineraries** — up to two transfers (three rides) with
  walking access, walking transfers between nearby stops and a 120 s transfer
  buffer. The search widens the walking radius and finally falls back to the
  nearest stops, so a home away from a main road still gets options. Nonsensical
  offers (a night bus hours away, a trip slower than walking) are dropped, and a
  dominated option with more transfers is hidden.
- **Step-by-step itinerary** — tapping an option expands it into the walk to the
  stop, each line with boarding/alighting stop and times, the change (or the
  short walk between stops), and the final walk. **Show on map** draws the whole
  journey.
- **Shortest first, then personalised** — the fastest option is always the first
  offer; the remaining options are ordered by the on-device Core ML preference
  model.
- **Live bus ETA inside the journey** — when a transit option includes an ANM
  bus, the app matches the live vehicle to the trip, computes its ETA at your
  boarding stop from the measured stop sequence (not stale trip-update times),
  and shows the bus on the map. The measured delay re-ranks direct bus options;
  later metro/train times on multi-leg trips are never shifted by it. Metro,
  funicular and rail legs stay schedule-only.
- **Live ANM bus GPS**: measured vehicle positions (not timetable
  interpolation) published as GTFS-Realtime by BusOne Proxy, refreshed every
  15 s.
- **Line picker** searchable, with direction and waiting-stop selection, and a
  live map of every bus currently reporting that direction.
- **On-device Core ML preference model**: learns from your past trips (route,
  mode, destination, time of day, weekend) and reorders offers for the current
  context. Nothing leaves the phone.
- **Person/vehicle avatars, tired-waiting animation and ride mode** (camera
  follows the boarded bus). The avatar follows the real Core Location fix and
  the map centres on it at launch.
- **Xcode previews** — the live map and directions sheet can be previewed in the
  canvas without launching the simulator; the preview uses a fixed midday
  timetable, bundled GTFS and simulated vehicles, with no network or location.

## Run it

The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
# feeds → GTFS/anm, GTFS/eav (git-ignored)
./scripts/fetch_feeds.sh

# GTFS → Resources/napoli_transit.json (bundled)
python3 scripts/build_transit_data.py

# Core ML preference model → Resources/PreferenceModel.mlmodel
python3 -m pip install --user coremltools numpy   # once
python3 scripts/build_preference_model.py

# regenerate the Xcode project
xcodegen generate
```

Open `NapoliMappa.xcodeproj` and run on an iOS 17+ simulator or device. The app
needs location permission to place the avatar and compute nearby stops.

### Xcode previews

`Sources/App/MapScreen.swift` ends with `#Preview` blocks for the live map and
the directions sheet. They build `AppModel(preview: true)`, which skips Core
Location, timers and networking, plans against a fixed midday timetable and
injects two sample buses on the first line of the itinerary. No simulator
launch is needed.

### Debug launch flags

Useful for simulator screenshots and demos:

```bash
SIMCTL_CHILD_SKIP_LOCATION=1 \
SIMCTL_CHILD_DEMO_ROUTE=185 \
SIMCTL_CHILD_DEMO_STOP=Carlo \
SIMCTL_CHILD_DEMO_TIRED=1 \
xcrun simctl launch booted com.emad.napolimappa
```

| Flag | Effect |
|---|---|
| `SKIP_LOCATION=1` | No permission prompt; stand at Piazza Dante |
| `DEMO_ORIGIN=lat,lon` | Stand at an explicit coordinate |
| `DEMO_ROUTE=185` | Track this route short name on launch |
| `DEMO_STOP=Carlo` | Pick this waiting stop (substring match) |
| `DEMO_TIRED=1` | Start in the tired waiting state |
| `DEMO_RIDING=1` | Board the nearest vehicle on launch |
| `DEMO_BOARD=1` | Board as soon as a vehicle appears (works with async live data) |
| `DEMO_PICKER=1` / `DEMO_PLANNER=1` | Open the line picker / legacy destination sheet |
| `DEMO_SEARCH=1` | Open the destination search sheet |
| `DEMO_QUERY=Garibaldi` | Pre-fill the search field (with `DEMO_SEARCH`) |
| `DEMO_PLACE=Garibaldi` | Pin the first matching place and show its place card |
| `DEMO_PREVIEW=1` | Render the SwiftUI preview state (fixed noon + simulated buses) |
| `DEMO_DIRECTIONS=Garibaldi` | Plan to the first stop matching the name |
| `DEMO_DIRECTIONS_MODE=car\|walk\|bike\|transit` | Choose the directions tab |
| `DEMO_DIRECTIONS_ROUTE=151` | Preview this line's journey on the map |
| `DEMO_DIRECTIONS_SHEET=0` | Keep the map + summary card instead of the sheet |
| `DEMO_OFFERS=1` + `DEMO_DESTINATION=Garibaldi` | Open ranked offers for a stop |
| `REALTIME_FIXTURE=/path` (DEBUG) | Read `vehicle-positions.json` + `trip-updates.json` from a folder instead of the network |

## Data sources

| Operator | Data | Source |
|---|---|---|
| ANM (bus, metro L1/L6, funicolari, tram, filobus) | GTFS static | `https://www.anm.it/google/google-transit.zip` (CC BY 4.0) |
| ANM surface buses | GTFS-Realtime (measured GPS + trip updates) | BusOne Proxy, `https://proxy.busone.app/anm/gtfs-rt/…` |
| EAV (Circumvesuviana, Cumana, Circumflegrea, bus) | GTFS static | `https://www.wimob.it/cfile/download.php?file=google-transit.zip` |

`scripts/build_transit_data.py` keeps services running on representative
weekday/Saturday/Sunday dates, prunes stops outside the Napoli bounding box
(40.78–40.92, 14.13–14.42), maps stops onto shape points and emits compact
arrays, including the original `trip_id` used to join live data. Regenerate it
whenever the feeds are refreshed.

### Realtime status

- **Where Gira Napoli / ANM GO get live buses**: both read ANM's internal AVL
  feed (Gira Napoli is built by LumiLab/UniNa with ANM). There is no documented
  public API or GTFS-RT endpoint from ANM itself.
- **What this app uses**: BusOne Proxy measures the same ANM bus GPS and
  republishes it as standards-compliant GTFS-Realtime. It is free for personal
  and non-profit use, with no API key; clients should send `X-BusOne-Client`
  (app + contact) and `X-BusOne-Use: personal`. Commercial distribution needs
  an agreement. BusOne drops measurements older than ~90 s; the app also
  ignores any vehicle timestamp older than two minutes.
- **Behaviour**: the feeds can legitimately be empty outside service hours.
  The card then says "No ANM bus is reporting on this line right now" instead
  of inventing positions. Vehicles whose feed entry has no `trip_id` cannot be
  assigned to a line and are skipped.
- **EAV**: the EAV feed contributes the Circumvesuviana/Cumana rail services
  within the city; they are schedule-only and outside the live view. The bundle
  contains no EAV bus routes.
- **Trains, metro, funiculars**: schedule data is bundled, but they are not part
  of the live view. The old ViaggiaTreno prototype is not wired in.

Matching rules: the feed's `route_id` is compared with the GTFS route id
(`ANM:` prefix removed), `direction_id` must match, and `trip_id` joins the
vehicle to its scheduled stops. The ETA at your boarding stop is
`scheduled arrival + delay`, where the delay is measured from the bus's current
`current_stop_sequence` against the timetable; TripUpdates are only used when a
vehicle has no sequence. Absolute trip-update times are ignored because they can
be several minutes behind the GPS feed. The app polls every 15 s and ignores
vehicle positions older than two minutes.

## Location

`LocationProvider` requests When-In-Use permission at launch, streams fixes to
`AppModel`, and the map draws the custom avatar at that coordinate (no system
blue dot). The first fix centres the map; the header's locate button re-centres
at any time. Denied permission and missing GPS show a banner with a Settings
shortcut. `SKIP_LOCATION=1` is only for simulator demos and stands at Piazza
Dante.

## Transit planning

Transit searches are door-to-door. A compact RAPTOR-style search walks from the
origin to nearby stops, rides any line in the timetable (bus, tram, trolleybus,
metro, rail and funicular), changes at the same stop or walks up to 350 m to a
nearby stop, and allows two transfers. The older direct/one-transfer planner
still contributes direct lines that the round-based search may prune.

Timetable times are capped at a 60-minute first wait and a 150-minute total
trip, and a journey is dropped if it is slower than simply walking. If the
1,200 m access radius finds nothing, the planner retries with a 2.5 km radius
and finally with the nearest 16 stops, so a home away from a main road still
gets an answer instead of "no public transport". After-midnight feed
artefacts (several stops packed into a few seconds) are rejected.

## Core ML preference model

`PreferenceFeatures` combines the offer (wait, ride, walk, transfers) with
personal signals computed on device from `TravelHistory`:

```
hour_sin, hour_cos, is_weekend,
mode_affinity, route_affinity, stop_affinity, familiarity,
wait_norm, ride_norm, walk_norm, transfers, recency
```

The bundled `PreferenceModel.mlmodel` is a single sigmoid layer with a
hand-tuned prior (history dominates, waiting/walking are penalised). The order
of features is shared between `scripts/build_preference_model.py` and
`Sources/Features/PreferenceEngine.swift`. If Core ML fails to load, the same
weights are used as a Swift fallback.

Trips are recorded when an offer is accepted (`TravelEvent` in
`UserDefaults`, last 500 events). After a few trips, offers around the usual
time and destination move up. A cold start simply follows the prior.

For transit, the ranking rule is deliberately two-level: the shortest current
travel time is always the first offer, and only the remaining itineraries are
ordered by the Core ML score. This keeps "fastest" predictable while still
letting personal habits choose between otherwise similar options.

## Project layout

```
Sources/
  App/        App entry, MapScreen, shared Color(hex:)
  Map/        MKMapView wrapper, person/vehicle/stop annotations, route overlays
  Models/     Stop, TransitRoute, Trip, Vehicle, TransitMode, DirectionsModels
  Data/       TransitStore (bundled GTFS), location, realtime clients
  Features/   AppModel, RoutePlanner, RaptorPlanner, DirectionsView,
              DestinationSearchView, PlaceSearchModel, line picker, trip
              planner, preference engine
Resources/    Asset catalog, napoli_transit.json, PreferenceModel.mlmodel
scripts/      fetch_feeds.sh, build_transit_data.py, build_preference_model.py
GTFS/         Downloaded feeds (git-ignored)
docs/         Screenshots
```

## Roadmap

- [x] Preprocess real ANM/EAV GTFS into a compact bundled feed
- [x] Load stops, routes, trips, stop times and shapes in the app
- [x] Line picker + direction and waiting-stop selection
- [x] Show vehicles on the chosen line with route geometry
- [x] Next-arrival prediction from the schedule
- [x] Destination search with ranked offers
- [x] Map-style place card with a single Directions action
- [x] On-device Core ML preference ranking
- [x] Live ANM bus GPS via BusOne Proxy (positions + trip updates)
- [x] Correct live user location with permission-state handling
- [x] Bus-only live view; remove train/metro realtime markers
- [x] Place search, destination pin and camera fit
- [x] Car / walk / bike directions via MapKit
- [x] GTFS transit itineraries, shortest first
- [x] Live bus ETA at the boarding stop, used to re-rank direct bus options
- [x] SwiftUI previews for the live map and directions
- [x] Door-to-door itineraries with two transfers and a step-by-step breakdown
- [ ] Turn-by-turn guidance and voice prompts
- [ ] Service alerts and vehicle occupancy from the live feed
- [ ] EAV bus realtime (no public BusOne feed today)
- [ ] Group platform-level stops into stations for cleaner search
- [ ] Background data refresh / over-the-air feed updates
- [ ] Public-release hardening: BusOne agreement, licenses, privacy, rate limits

## Attribution

ANM GTFS data is published under CC BY 4.0. EAV data is published by EAV via
its developer feed. Live ANM positions and trip updates are processed and
published by [BusOne Proxy](https://proxy.busone.app/anm); original data
remains with ANM. Map tiles and geocoding are provided by Apple MapKit.
Trenitalia/ViaggiaTreno is an unofficial integration and is not part of the
current UI.
