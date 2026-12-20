# HowToGo

An iOS navigation and public-transport app for Naples, built on MapKit — search
any place, compare car, walk, bike and transit, and see live ANM buses on the
route you are about to take. The map uses a little person avatar instead of the
blue location dot, and the avatar gets tired while you wait.

| Transit journey with a live bus | Door-to-door itinerary | Search card over the map |
|---|---|---|
| ![Journey](docs/shot-journey.jpg) | ![Transit](docs/shot-transit.jpg) | ![Search](docs/shot-r6-step3-light.jpg) |

| Station circles | 3D map and glass controls | Place card with Directions |
|---|---|---|
| ![Stations](docs/shot-r6-step5-light.jpg) | ![3D map](docs/shot-r6-step4-light-3d.jpg) | ![Place](docs/shot-r6-step6-place.jpg) |

| Saved places: Edit mode | Saved places: swipe to delete |
|---|---|
| ![Saved list edit mode](docs/shot-r7-saved-edit.jpg) | ![Saved list swipe delete](docs/shot-r7-saved-swipe.jpg) |

## What works today

- **Real ANM + EAV data** — 2,437 stops, 122 routes, 23,042 trips (22,921
  active weekday/Saturday/Sunday profile trips plus 121 display-only Line 2
  geometry trips), preprocessed into an 8.3 MiB bundle limited to the comune di
  Napoli and the Phlegraean corridor. See `docs/DATA-QUALITY.md`.
- **One search card over the map** — a single bottom sheet (a side panel on
  iPad and in landscape) replaces the old separate search and destination
  sheets. At rest it shows saved-place chips, an **Add** chip and the Saved
  list with **Edit** plus **Recent** searches; typing expands the sheet to show
  MapKit results and stop matches from the bundled feed. Choosing a result or a
  journey keeps the place card / directions UI inside the same sheet, and the
  map stays interactive behind the medium detent. The map screen has exactly
  one search field.
- **Optional saved-place names** — tapping the bookmark on a search result or
  place card offers a short naming sheet with **Home / Work / Uni** chips,
  **Save** and **Skip**. Skipping or leaving the field empty keeps the place's
  own name or address; entered names are trimmed and capped at 40 characters.
  Saved places can be renamed, reordered, and removed from the Saved list or
  place card. Every delete asks for confirmation first; deleting a batch asks
  once (**Remove N places?**). They stay in App Group
  `group.com.emad.howtogo` as JSON, so widgets read the same list, the watch
  receives it over `WatchConnectivity`, and `howtogo://route?saved=<id>` still
  opens directions to a saved place.
- **Recent searches (72 hours)** — up to 30 recent destinations are kept newest
  first on this iPhone only, outside the App Group so widgets and the watch
  never see them. Searching an existing entry updates its date instead of
  duplicating it; entries older than 72 hours are purged at launch, on read and
  when the app returns to the foreground. The search card shows a **Recent**
  section with relative age, swipe-to-delete and **Clear** with confirmation.
- **2D/3D map controls and layers** — the top-right controls toggle between a
  flat 2D map and a pitched (~60°) 3D map, pick Standard / Hybrid / Satellite,
  recenter and open Saved. The map-control row has four equal glass controls
  and no Settings or Privacy entry. The style/3D choice is remembered across
  launches.
  Rotate and tilt gestures are enabled; a custom compass resets north and the
  built-in one is hidden. Journey fitting and trip-following keep working in
  both modes.
- **Station badges and numbered stops** — rail-like stations are drawn as
  Apple Maps-style filled badges in the line colour (neutral blue-grey at
  interchanges) with a white SF Symbol glyph, thin outline and soft shadow:
  28 pt local / 34 pt interchange / 40 pt central, glyph >= 14 pt, never
  shrinking at any zoom. Boarding/alighting stops stay at least 34 pt and
  names render below in `.caption` semibold with a thin halo; collision
  priority lets more important stations win. Tapping a numbered bus stop opens
  a glass stop-timing card with the next departures and Live/Scheduled tags;
  the card stays below the floating header, above the bottom sheet, is
  dismissible via **Close** or a tap on empty map, and is localised for
  VoiceOver. Picking a bus line draws every
  stop of that line numbered 1..N from `direction.stopIndices`; a loop stop
  appearing twice shows both numbers ("3 · 17") on one marker. First/last
  stops are 34 pt with start/finish glyphs; boarding/alighting invert to
  filled line colour + white digits; outside-leg stops use a lighter tint at
  the same size. `BusStopDeclutter` is a pure zoom policy (low =
  first/last/boarding/alighting/every fifth, medium = every second, high =
  all) via `displayPriority` — it hides whole markers instead of shrinking
  badges. While a journey is picked, the map shows only that journey's own
  lines, stations and vehicles: rail stations from other lines disappear and
  the remaining badges use the picked line's colour and names, while the
  idle/tracked-line base map keeps its zoom-filtered station layer.
- **Transit lines on demand** — idle/launch draws zero transit line
  polylines. A chosen line or journey/trip draws the full line as a light
  tint plus the rider's leg in the strong colour; clearing the selection
  removes every overlay. The overlay id is stable so a 1-second refresh tick
  never rebuilds polylines. MapKit overlay/annotation mutations happen during
  `updateUIView` (overlays → camera fit → station/bus annotations → vehicle
  markers) to avoid MapKit's internal timer conflicting with annotation
  changes.
- **Liquid Glass with a material fallback (iOS 17+)** — on iOS 26 the custom
  floating map controls, banners, place-card buttons and iPad side panel use
  Liquid Glass (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`
  / `.glassProminent`); on iOS 17–25 the same surfaces fall back to
  `.ultraThinMaterial` with the same outline. Native sheets and toolbars keep
  their own chrome, glass is never layered on glass, and Reduce Transparency
  switches to an opaque fill while Increase Contrast strengthens outlines.
- **English and Italian** — user-facing strings live in
  `Resources/Localizable.xcstrings`; Round 6 additions (search card, naming,
  deletion, recents, map controls, station labels) are
  translated to Italian, with formatted strings using positional arguments.
- **Home-screen widgets** — the small widget shows a MapKit snapshot with the
  nearest saved place; the medium widget adds up to three saved-place buttons
  that deep-link into directions. Widgets render only the app's last-known
  location and saved places, show “Updated HH:mm”, and refresh every 20 minutes
  or immediately after a save and a significant move. They never call BusOne.
- **Four travel modes** — car and walking use MapKit directions; bike reuses the
  walking geometry priced at ~15 km/h (MapKit has no cycling profile); transit
  uses the bundled GTFS timetable.
- **Sensible door-to-door transit itineraries** — up to two transfers (three
  rides) with walking access, walking transfers between nearby stops and a 120 s
  transfer buffer. The search widens the walking radius and finally falls back
  to the nearest stops, so a home away from a main road still gets options.
  A route policy then hides offers no rider would take: 25-minute total walks,
  12-minute opening walks unless nothing else works, journeys far slower than
  the fastest option, backtracking loops, one-stop transfer rides, more than one
  walking transfer, 20-minute waits, and dominated options with extra changes.
  If every rule would empty the list, the limits relax step by step.
- **Step-by-step itinerary with real walking geometry** — tapping an option
  expands it into the walk to the stop, each line with boarding/alighting stop
  and times, the change (or the short walk between stops), and the final walk.
  Every access, transfer and egress walk is routed with MapKit walking
  directions, including auto-selected and re-ranked offers; the measured duration
  replaces the planner's estimate in the list, detail and Live Activity. A long
  straight line is never drawn: while routes load the walk is omitted with a
  spinner, and only a short (≤600 m) dashed connector is used after retries fail.
  **Show on map** draws the whole journey and frames the current leg.
- **Personalised ordering inside a reasonable set** — after the route policy,
  only options within the regret/walk/transfer limits are considered. The
  fastest option is always shown, and the first item is marked **Best for you**
  with a short reason (“Shorter walk”, “Metro is faster from here”, “You usually
  take this here”). A slower habit is never promoted over a much better option,
  and a bounded exploration rule occasionally shows another mode when the
  choices are within three minutes.
- **Live buses on every leg** — every ANM bus leg in an itinerary gets its live
  vehicle, ETA at that leg's boarding stop and delay, not just the first bus.
  The map and cards focus the leg you are about to board. Vehicles older than
  two minutes, or already past your boarding stop, are ignored. Metro, funicular
  and rail legs stay schedule-only.
- **Live Activity for every followed trip** — **Follow trip** starts a
  lock-screen and Dynamic Island activity from the current `TripProgress` leg
  for buses, metro, rail, tram, funicular, EAV and Trenitalia. It shows the
  phase (walking to stop → waiting → on board → transfer walk → arrived), the
  line colour, leg number/count, boarding and alighting stops, a live or
  **SCHEDULED** badge, **Updated HH:mm** and a stale date. A two-ride trip updates
  the same activity in place when it advances to leg 2. Only ANM surface buses
  can show **LIVE**; scheduled modes never show a moving vehicle dot. Tapping the
  activity opens `howtogo://trip`. Background location is enabled only while a
  trip is followed, and foreground notifications still show a banner and play
  their sound.
- **Apple Watch companion** — the watch shows the current leg (phase, leg
  number/count, line, stops, countdown, scheduled/live flag) and the
  saved-places list with a **Route here** button. A route request wakes the
  phone's normal directions flow and the watch confirms with a haptic. The watch
  target has no BusOne/ANM client and never fetches transit data itself.
- **Arrival and leave-time countdown** — each offer shows how many stops away
  the live bus is and when to leave (“Leave in 9 min”). While riding, the card
  shows “Get off in N stops” with the next stop. Following a trip schedules one
  local reminder per upcoming ride leg: a live ANM leg uses its measured ETA,
  while a scheduled metro/rail/tram/funicular/EAV leg says “scheduled”.
  Reminders are always on for a started or followed trip; iOS asks for
  notification permission the first time you press Start trip or I'm waiting,
  and a denial silently skips reminders without asking again.
- **Live ANM bus GPS**: measured vehicle positions (not timetable
  interpolation) published as GTFS-Realtime by BusOne Proxy, refreshed every
  15 s.
- **Per-line colours** — overlays, line chips, the line picker and live vehicles
  use the operator's GTFS colour when it is usable; otherwise a stable
  high-contrast colour is derived from the route id. The line you are boarding
  is drawn solid over the dimmed full route.
- **Timetable freshness** — the bundle records when it was built and when the
  operator calendar ends. The map shows a banner after 30 days or past the end
  date, and a weekly workflow refreshes the data through a pull request.
- **Italian holidays** — national holidays, including Easter Sunday and Easter
  Monday, use the Sunday timetable profile.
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
- **Modular state ownership** — widget publishing, saved places/recents glue,
  location policy, realtime vehicle matching, trip lifecycle/navigation and
  directions planning live in focused `@MainActor` coordinators owned by
  `AppModel` (1,757 lines). Each extraction was pinned first by characterization
  tests and preserves every screen, route, notification and widget payload.
- **Tests** — a small hand-written timetable exercises the route policy, the
  documented 59-minute three-vehicle journey, freshness rules and the holiday
  calendar. Additional suites cover MapKit walking resolution with stubbed
  providers, the five-phase multi-leg `TripProgress` state machine (GPS jitter,
  hysteresis and late buses), journey overlays, all-mode Live Activity payloads,
  per-leg notification plans, the watch payload and the Live Activity target
  wiring, recent searches (72-hour boundary, dedupe, cap, persistence, Delete
  a history reset), optional saved-place names / confirmed deletion, map-camera
  logic, station/stop selection, view models, Italian localisation and the six
  Round 10 coordinator characterizations. The full suite is 190 XCTest, 132
  Swift Testing tests in 26 suites and 16 XCUITests; the UI tests launch the
  app, check the single search card, save a place with Skip, confirm deletes
  and cover the Round 7 map/saved-list, Round 11 stop interactions and the
  Round 14 absence of the Settings/Privacy entry.
- **App Store privacy manifest** — `Resources/PrivacyInfo.xcprivacy` ships in
  the app and widget extension: no tracking, no collected data, only
  `UserDefaults` required reasons `CA92.1` and `1C8F.1`. `PrivacyManifestTests`
  checks the bundled manifest; see `docs/PRIVACY.md`.

## Localisation

The app is localised in English and Italian through
`Resources/Localizable.xcstrings`. The Xcode project is generated with
`SWIFT_EMIT_LOC_STRINGS: YES`, so `String(localized:)`, `LocalizedStringResource`
and SwiftUI text literals are extracted into the string catalog. Formatted
strings use positional arguments so Italian word order stays natural. The UI
follows the device language; changing the simulator language is enough to see
the Italian strings.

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

Open `HowToGo.xcodeproj` and run the `HowToGo` scheme on an iOS 17+ simulator or
device. The app needs location permission to place the avatar and compute
nearby stops. The `HowToGoWatch` scheme runs the watch app on a paired watch
simulator (watchOS 10+); the watch shows its empty state until the phone app
has been opened once and has an active trip or saved places to send.

### Tests

The unit tests use a small fixture timetable and a fixed clock; they do not need
the network or the simulator's location.

```bash
# regenerate after adding/removing source or test files
xcodegen generate

# opt-in SwiftLint rules (force casts/tries/unwraps, empty count/string)
./scripts/lint.sh

# pick any installed iOS 17+ simulator
xcrun simctl list devices available

xcodebuild -project HowToGo.xcodeproj -scheme HowToGo \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  CODE_SIGNING_ALLOWED=NO test
```

Transit data checks are independent of Xcode:

```bash
python3 scripts/validate_transit_data.py
python3 -m unittest scripts/test_validate_transit_data.py -v
```

`DEBUG_PLAN=1` (below) prints the planner timing, access-stop counts, policy
filter counts and the first options. Add it to the simulator launch to compare
changes:

```bash
SIMCTL_CHILD_DEBUG_PLAN=1 xcrun simctl launch --console-pty booted com.EmadShakerTamrin.HowToGo
```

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
xcrun simctl launch booted com.EmadShakerTamrin.HowToGo
```

| Flag | Effect |
|---|---|
| `SKIP_LOCATION=1` | No permission prompt; stand at Piazza Dante |
| `DEMO_ORIGIN=lat,lon` | Stand at an explicit coordinate |
| `DEMO_ROUTE=185` | Track this route short name on launch |
| `DEMO_STOP=Carlo` | Pick this waiting stop (substring match) |
| `DEMO_MAP_CENTER=lat,lon` (DEBUG) | Frame the map at an explicit coordinate (screenshots) |
| `DEMO_MAP_SPAN=0.02` (DEBUG) | Latitude delta for `DEMO_MAP_CENTER` |
| `DEMO_HIDE_STOP_CARD=1` (DEBUG) | Keep the stop-timing card closed (screenshots) |
| `DEMO_TIRED=1` | Start in the tired waiting state |
| `DEMO_RIDING=1` | Board the nearest vehicle on launch |
| `DEMO_BOARD=1` | Board as soon as a vehicle appears (works with async live data) |
| `DEMO_PICKER=1` / `DEMO_PLANNER=1` | Open the line picker / open the search card (legacy alias) |
| `DEMO_SEARCH=1` | Open the search card with the keyboard focused |
| `DEMO_QUERY=Garibaldi` | Pre-fill the search field |
| `DEMO_RESET_SAVED_PLACES=1` | Clear saved places at launch (UI-test/screenshot setup) |
| `DEMO_REDUCE_TRANSPARENCY=1` | Force the opaque Reduce Transparency surface |
| `DEMO_GLASS_FALLBACK=1` | Force the pre-iOS-26 material path on a newer simulator |
| `DEMO_PLACE=Garibaldi` | Pin the first matching place and show its place card |
| `DEMO_PREVIEW=1` | Render the SwiftUI preview state (fixed noon + simulated buses) |
| `DEMO_TIME=08:00` | Plan as if it were this time today |
| `DEMO_DIRECTIONS=Garibaldi` | Plan to the first stop matching the name |
| `DEMO_DIRECTIONS_MODE=car\|walk\|bike\|transit` | Choose the directions tab |
| `DEMO_DIRECTIONS_ROUTE=151` | Preview this line's journey on the map |
| `DEMO_DIRECTIONS_SHEET=0` | Keep the map + summary card instead of the sheet |
| `DEMO_OFFERS=1` + `DEMO_DESTINATION=Garibaldi` | Open ranked offers for a stop |
| `DEBUG_PLAN=1` (DEBUG) | Print planner timing, access stops, policy counts and options |
| `REALTIME_FIXTURE=/path` (DEBUG) | Read `vehicle-positions.json` + `trip-updates.json` from a folder instead of the network |

## Targets and capabilities

| Target | Bundle id | What it is |
|---|---|---|
| `HowToGo` | `com.EmadShakerTamrin.HowToGo` | iOS app: map, search, directions, saved places |
| `HowToGoWidgets` | `com.EmadShakerTamrin.HowToGo.widgets` | WidgetKit extension: saved-place widgets and the trip Live Activity UI |
| `HowToGoWatch` | `com.EmadShakerTamrin.HowToGo.watchkitapp` | watchOS companion embedded in the phone app |
| `HowToGoTests` | `com.EmadShakerTamrin.HowToGo.tests` | XCTest bundle for the planner, data, walking, saved places, widgets, activities and watch payloads |

The app and widget share App Group `group.com.emad.howtogo` for saved places
and the last-known location. The URL scheme is `howtogo`: `howtogo://route?saved=<id>`
opens a saved place and `howtogo://trip` opens the current followed leg. The
watch gets its data from the phone over `WatchConnectivity`; it has no App Group,
GTFS bundle, BusOne client or direct network access.

## Free-account limits

A free Apple ID personal team is enough to build and run this project on a
simulator and usually on a device, but expect these limits:

- provisioning expires after 7 days and must be refreshed;
- App Groups, Live Activities and the watch companion capability may not be
  available without a paid developer account. Without the App Group, saved
  places still work inside the app, but the widget cannot read them; a Live
  Activity request is refused when activities are not authorized; and the
  watch target may need the companion relationship enabled manually in Signing
  & Capabilities;
- background location is best effort because the app asks for When-In-Use
  permission, not Always;
- there is no APNs or backend. A Live Activity updates only while iOS lets the
  app run, and the watch syncs only when the phone app has run at least once;
- **BusOne Proxy is for personal, non-commercial use.** This project is a
  personal iOS app; BusOne Proxy is not a general public API. Commercial or
  public distribution needs a BusOne agreement, and the app must keep sending
  `X-BusOne-Client` and `X-BusOne-Use: personal` with no query parameters or
  body. Do not add a BusOne destination/stop search endpoint without updating
  `docs/PRIVACY.md` and the App Store Connect answers first.

## Data sources

| Operator | Data | Source |
|---|---|---|
| ANM (bus, metro L1/L6, funicolari, tram, filobus) | GTFS static | `https://www.anm.it/google/google-transit.zip` (CC BY 4.0) |
| ANM surface buses | GTFS-Realtime (measured GPS + trip updates) | BusOne Proxy, `https://proxy.busone.app/anm/gtfs-rt/…` |
| EAV (Circumvesuviana, Cumana, Circumflegrea, bus) | GTFS static | `https://www.wimob.it/cfile/download.php?file=google-transit.zip` |
| Trenitalia (Metro Line 2, Campi Flegrei–S. Giovanni Barra corridor only) | GTFS static | [`deryclem/trenitalia-gtfs`](https://github.com/deryclem/trenitalia-gtfs), CC BY 4.0 |

`scripts/fetch_feeds.sh` downloads all three feeds. The Trenitalia import keeps
only the Line 2 corridor (Pozzuoli Solfatara to S. Giovanni Barra) and drops
through trains to Salerno and Caserta, so regional services never appear as
city metro runs. In this snapshot the Pozzuoli Solfatara–Campi Flegrei segment
is scheduled to start on 2027-04-11, after the feed's current profile dates;
the active corridor is Campi Flegrei–S. Giovanni Barra.

`scripts/build_transit_data.py` keeps services running on representative
weekday/Saturday/Sunday dates, maps Italian public holidays onto the Sunday
profile, prunes stops outside the Napoli and Phlegraean service box
(40.75–40.93, 14.03–14.45), maps stops onto shape points and emits compact
arrays, including the original `trip_id` used to join live data. It also
records the build time and the earliest operator calendar end date. Regenerate
it whenever the feeds are refreshed.

### Data freshness

`Resources/napoli_transit.json` carries `generated` and `service_end` metadata.
The map shows a small banner once the bundle is more than 30 days old or after
the calendar's last service day; an unknown build date is also called out.

`.github/workflows/refresh-gtfs.yml` runs `scripts/fetch_feeds.sh` and
`scripts/build_transit_data.py` every Monday. It commits the rebuilt bundle to
a `refresh-gtfs` branch and opens a pull request against `main`; it never pushes
to `main` itself. Review the stop/route/trip counts before merging. The workflow
can also be run manually from the Actions tab.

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
- **Trains, metro, funiculars**: schedule data is bundled, but only ANM
  surface buses are in the live view. Metro Line 2 is imported from the
  Trenitalia GTFS feed; it is schedule-only.
- **GTFS-RT licence check**: EAV's public Open Data page
  (`https://www.eavsrl.it/open-data/`) publishes static GTFS under the Italia
  Open Data Licence 2.0 and lists no GTFS-Realtime or vehicle-position feed. The
  only clearly licensed Trenitalia GTFS-RT feed found is Trenitalia **France**
  on `transport.data.gouv.fr`, which does not cover Campania. No clearly public,
  GTFS-RT-licensed feed was found for Trenitalia Italy or Line 2, so they remain
  scheduled and are never given a live vehicle dot.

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

The lookup tables (stop → trips, route directions, shapes and a coarse spatial
grid of stops) are built once when the store loads. The remaining timetable
walk runs on the concurrent executor through a `@concurrent` planner entry
point, so opening the directions sheet stays responsive. On three fixed simulator journeys, planning fell
from roughly 850–930 ms to 117–162 ms without changing the results; see
`docs/reports/REPORT.md` for the measurements.

`SensibleRoutePolicy` then filters and orders the survivors. Its limits and
progressive relaxation are covered by XCTest with a small fixture timetable,
including the documented 59-minute, three-vehicle journey that starts with a
13-minute walk.

## Learned journey preferences

The primary Directions list uses a decision log and an on-device learner:

- **One row per real choice.** Each time a journey list is shown and an option
  is chosen, `DecisionLog` appends the timestamp, a coarse origin/destination
  cell (~150 m) plus a zone id, every offered option with the same feature
  vector used for ranking, the chosen option, the system's first-ranked option
  and whether the choice was an override. The JSON file lives in the app's
  private Application Support directory and keeps the newest 2000 rows.
- **Shared features.** `JourneyContext`/`JourneyFeatures` are built once and
  used for both training and ranking: time of day, coarse location, nearest
  stop and walk access per mode, relative wait/ride/walk/transfer metrics, mode
  one-hots and location/time-conditioned affinity. There is no global "most
  used mode" feature.
- **Rules first.** `PersonalisationPolicy` computes the reasonable set before
  any learning: regret at most `max(10 min, 25%)`, walking inside the sensible
  limits, and at most one change above the fewest. The fastest option is always
  kept and personalisation can only reorder this set. A much slower habit is
  never promoted; a decisive improvement (or a long habitual first walk) limits
  the list to the better option and near-equals. A bounded exploration shows
  another mode only after a long habit streak, about once per ten decisions and
  only when options are within three minutes.
- **On-device learner.** A small softmax logistic model starts from the hand
  weights, uses the chosen option as the positive and every other shown option
  as a negative, trains for a fixed number of deterministic epochs with a small
  learning rate and L2, and retrains in the background every five decisions.
  Its weights are saved in the app's Documents directory. The final score is
  `(1 - w) * prior + w * learned` with `w = min(0.7, decisions / 60)`. The last
  20% of decisions is held out; the learned part is only enabled if it beats
  the prior there. A history reset deletes the learned file and returns to the
  prior.
- **Create ML is not used in the app.** Create ML is macOS-only. `MLUpdateTask`
  could update a Core ML model on device, but this project's bundled
  `PreferenceModel` is a fixed hand-weighted sigmoid, not an updatable model
  with training inputs, and validating an update loop in the simulator was not
  practical for this round. The round explicitly allows the Swift online
  learner fallback, so it is used behind the same `PreferenceScorer` interface.
- **Privacy.** Personalisation runs silently on-device and is always on.
  Learning data never leaves the phone. There is no server, analytics or upload;
  the coarse cell and zone are the only persisted location. HowToGo has no
  in-app Settings or Privacy screen, so there is no on/off switch; learning can
  only reorder the sensible set and never removes or hides an option.
- **Replay.** `PersonalisationReplay` re-runs a decision log offline and reports
  top-1 agreement and average extra minutes of the first suggestion versus the
  fastest. The replay test asserts the first suggestion stays within three
  minutes of the fastest on a synthetic log.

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

For transit, the planner ranks the route-policy survivors with the Core ML
score, then `SensibleRoutePolicy.preferFewerTransfers` promotes an option up to
five minutes slower when it needs fewer changes. Personal habits still choose
between otherwise similar options, but changing lines is penalised.

## Project layout

```
WatchApp/     watchOS SwiftUI companion (trip + saved places)
Sources/
  App/        App entry, MapScreen, MapCardView (single search/directions
              sheet), SearchViewModel, SavedPlacesViewModel, MapControlsModel,
              GlassBackground (Liquid Glass + material fallback), route colours
  Map/        MKMapView wrapper, person/vehicle annotations, station circles and
              clustering (StationLayout, StopPlan, StationAnnotationView),
              MapCameraHelper, route overlays and cased polyline renderer
  Models/     Stop, TransitRoute, Trip, Vehicle, TransitMode, DirectionsModels,
              RecentSearch, SavedPlace, TripProgress (current-leg model),
              Live Activity attributes
  Data/       TransitStore (bundled GTFS), TransitFreshness, RecentSearchesStore
              (app container, 72 h), SavedPlacesStore (App Group), location,
              realtime
  Features/   AppModel (orchestrator), WidgetPublishingCoordinator,
              SavedPlacesCoordinator, LocationTrackingCoordinator,
              RealtimeCoordinator, TripCoordinator, DirectionsCoordinator,
              PersonalisationService, RoutePlanner, RaptorPlanner,
              SensibleRoutePolicy, WalkingRouter (+ MapKit provider boundary),
              JourneyOverlayBuilder, DirectionsView, OffersView,
              SavedPlacesView, SavedPlacesController, SavedPlaceNaming,
              PlaceSearchModel, LinePickerView, preference engine, Live Activity
              builder, trip notification planner
  Watch/      shared watch payloads + phone WatchConnectivity bridge
Resources/    Asset catalog, Localizable.xcstrings (EN + IT), napoli_transit.json,
              PreferenceModel.mlmodel
Tests/        XCTest + Swift Testing suites + fixture timetable
UITests/      Launch-level UI tests (single search card, save with Skip, delete
              confirmation)
scripts/      fetch_feeds.sh, build_transit_data.py, build_preference_model.py,
              lint.sh
.github/      CI and the weekly GTFS refresh workflow
GTFS/         Downloaded feeds (git-ignored)
docs/         Screenshots, ARCHITECTURE.md, PRIVACY.md, DATA-QUALITY.md;
              docs/reports/ holds the historical round reports (REPORT*.md)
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
- [x] GTFS transit itineraries, fastest within the sensible-route limits
- [x] Live bus ETA at the boarding stop, used to re-rank direct bus options
- [x] SwiftUI previews for the live map and directions
- [x] Door-to-door itineraries with two transfers and a step-by-step breakdown
- [x] Per-line route colours on overlays, chips and live vehicles
- [x] Live vehicle, ETA and arrival countdown on every bus leg
- [x] Leave-time countdown, get-off progress and a local reminder
- [x] Sensible route policy with progressive relaxation and XCTest
- [x] Planner off the main actor, with stop/trip indexes and a spatial grid
- [x] Bundle generation/service-end metadata, freshness banner and weekly PR
- [x] Italian public holidays mapped to the Sunday timetable profile
- [x] Apple Watch companion with active-trip, saved places and route-here haptics
- [x] Real MapKit walking geometry for every access, transfer and egress walk
- [x] Current-leg `TripProgress` model with auto-advance and manual focus
- [x] Live Activity and per-leg reminders for buses, metro, rail, tram and funicular
- [x] Optional saved-place names and confirmation before deleting saved places
- [x] 72-hour recent searches (max 30, dedupe, swipe delete, Clear)
- [x] Single map search card with detents, saved chips and iPad side panel
- [x] 2D/3D toggle, map layers, custom compass and remembered camera mode
- [x] Station badges and numbered bus stops (decluttered), transit lines on demand
- [x] Liquid Glass on custom floating controls with an iOS 17 material fallback
- [x] Search, saved-place and map-control view models injected via environment
- [x] Italian translations for Round 6 strings and localisation tests
- [x] Split `AppModel` into six characterization-tested coordinators (1,757 lines) and moved reports into `docs/reports/`
- [ ] Turn-by-turn guidance and voice prompts
- [ ] Service alerts and vehicle occupancy from the live feed
- [ ] EAV bus realtime (no public BusOne feed today)
- [ ] Group platform-level stops into stations for cleaner search
- [ ] Background data refresh / over-the-air feed updates
- [ ] Public-release hardening: BusOne agreement, licenses, privacy, rate limits

## Attribution

ANM GTFS data is published under CC BY 4.0. EAV data is published by EAV via
its developer feed. Metro Line 2 data comes from
[`deryclem/trenitalia-gtfs`](https://github.com/deryclem/trenitalia-gtfs),
an unofficial GTFS conversion of Trenitalia's official NeTEx data on Italy's
National Access Point, licensed CC BY 4.0. Live ANM positions and trip updates
are processed and published by [BusOne Proxy](https://proxy.busone.app/anm);
original data remains with ANM. Map tiles and geocoding are provided by Apple
MapKit.
