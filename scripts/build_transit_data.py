#!/usr/bin/env python3
"""Build a compact transit JSON for HowToGo from ANM + EAV GTFS feeds.

- keeps only stops/trips inside the comune di Napoli bounding box
- keeps three service profiles: weekday, Saturday, Sunday
- maps Italian public holidays onto the Sunday profile
- prunes each trip to its stops inside the box
- includes shape geometry so vehicle avatars can follow streets
- records the build time and the operator calendar's last service date
- emits Resources/napoli_transit.json (bundled with the app)

Usage: python3 scripts/build_transit_data.py
"""

import csv
import datetime
import json
import math
import os
import sys
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FEED_DIR = os.path.join(ROOT, "GTFS")
OUT_PATH = os.path.join(ROOT, "Resources", "napoli_transit.json")

# Napoli and the Phlegraean corridor served by the Cumana, Circumflegrea and
# Metro Line 2 (Pozzuoli, Lucrino, Torregaveta). The old box stopped at
# 14.13 E and silently cut the Cumana at Gerolomini.
BBOX = (40.75, 14.03, 40.93, 14.45)

MODE_BY_ROUTE_TYPE = {
    0: "tram",
    1: "metro",
    2: "rail",
    3: "bus",
    7: "funicular",
    11: "trolleybus",
}

# Naples Metro Line 2 is published by Trenitalia inside its national "MET"
# route together with regional continuations to Salerno and Caserta. Import only
# the metro corridor, station by station, so a Salerno train never appears as a
# city metro line.
TRENITALIA_LINE2_STOPS = {
    "POZZUOLI SOLFATARA",
    "BAGNOLI AGNANO TERME",
    "CAVALLEGGERI AOSTA",
    "NAPOLI CAMPI FLEGREI",
    "NAPOLI PIAZZA LEOPARDI",
    "NAPOLI MERGELLINA",
    "PIAZZA AMEDEO",
    "NAPOLI MONTESANTO",
    "PIAZZA CAVOUR",
    "NAPOLI PIAZZA GARIBALDI",
    "NAPOLI GIANTURCO",
    "NAPOLI S.GIOVANNI BARRA",
}

TRENITALIA_LINE2_ROUTE = "IT::Line:railTRENITALIA:80083"

FEEDS = [
    {"name": "ANM", "dir": "anm"},
    {"name": "EAV", "dir": "eav"},
    {
        "name": "TRENITALIA",
        "dir": "trenitalia",
        "route_ids": {TRENITALIA_LINE2_ROUTE},
        "stop_names": TRENITALIA_LINE2_STOPS,
        # Drop through trains from Salerno/Caserta even though their corridor
        # stops are inside the feed, rather than relabelling them as metro runs.
        "require_all_stops": True,
        "route_overrides": {
            TRENITALIA_LINE2_ROUTE: {
                "short": "L2",
                "long": "Metropolitana Linea 2",
                "mode": "metro",
                "color": "00843D",
            }
        },
    },
]

# bit 1 = weekday (Mon-Fri), bit 2 = Saturday, bit 4 = Sunday
WEEKDAY_BITS = {0: 1, 1: 1, 2: 1, 3: 1, 4: 1, 5: 2, 6: 4}


def easter_sunday(year):
    """Anonymous Gregorian algorithm."""
    a = year % 19
    b, c = divmod(year, 100)
    d, e = divmod(b, 4)
    f = (b + 8) // 25
    g = (b - f + 1) // 3
    h = (19 * a + b - d - g + 15) % 30
    i, k = divmod(c, 4)
    l = (32 + 2 * e + 2 * i - h - k) % 7
    m = (a + 11 * h + 22 * l) // 451
    month = (h + l - 7 * m + 114) // 31
    day = ((h + l - 7 * m + 114) % 31) + 1
    return datetime.date(year, month, day)


def italian_holidays(year):
    days = {
        datetime.date(year, 1, 1),    # Capodanno
        datetime.date(year, 1, 6),    # Epifania
        datetime.date(year, 4, 25),   # Festa della Liberazione
        datetime.date(year, 5, 1),    # Festa del Lavoro
        datetime.date(year, 6, 2),    # Festa della Repubblica
        datetime.date(year, 8, 15),   # Ferragosto
        datetime.date(year, 11, 1),   # Tutti i Santi
        datetime.date(year, 12, 8),   # Immacolata Concezione
        datetime.date(year, 12, 25),  # Natale
        datetime.date(year, 12, 26),  # Santo Stefano
    }
    easter = easter_sunday(year)
    days.add(easter)
    days.add(easter + datetime.timedelta(days=1))
    return days


def is_italian_holiday(day):
    return day in italian_holidays(day.year)


def representative_dates():
    today = datetime.date.today()
    dates = {}
    for bit, target in ((1, 0), (2, 5), (4, 6)):  # Monday, Saturday, Sunday
        candidate = today + datetime.timedelta(days=(target - today.weekday()) % 7)
        # A public holiday on a weekday or Saturday runs the Sunday timetable,
        # so never use one to build the weekday/Saturday profile.
        while bit != 4 and is_italian_holiday(candidate):
            candidate += datetime.timedelta(days=7)
        dates[bit] = candidate.strftime("%Y%m%d")
    return dates


def service_end(feed_dir):
    """Latest calendar date mentioned by one operator feed."""
    last = None
    calendar = os.path.join(feed_dir, "calendar.txt")
    if os.path.exists(calendar):
        for row in read_csv(calendar):
            end = (row.get("end_date") or "").strip()
            if len(end) == 8 and (last is None or end > last):
                last = end
    calendar_dates = os.path.join(feed_dir, "calendar_dates.txt")
    if os.path.exists(calendar_dates):
        for row in read_csv(calendar_dates):
            date = (row.get("date") or "").strip()
            if len(date) == 8 and (last is None or date > last):
                last = date
    return last


def read_csv(path):
    with open(path, encoding="utf-8-sig", newline="") as handle:
        yield from csv.DictReader(handle)


def in_box(lat, lon):
    return BBOX[0] <= lat <= BBOX[2] and BBOX[1] <= lon <= BBOX[3]


def parse_time(value):
    if not value:
        return None
    parts = value.strip().split(":")
    if len(parts) != 3:
        return None
    hours, minutes, seconds = (int(part) for part in parts)
    return hours * 3600 + minutes * 60 + seconds


def active_services_by_date(feed_dir, dates):
    """service_id -> bitmask of the representative dates it runs on."""
    masks = {}
    calendar_dates = os.path.join(feed_dir, "calendar_dates.txt")
    if os.path.exists(calendar_dates):
        for row in read_csv(calendar_dates):
            bit = next((b for b, d in dates.items() if d == row["date"]), None)
            if bit is None:
                continue
            service = row["service_id"]
            masks.setdefault(service, 0)
            if row["exception_type"] == "1":
                masks[service] |= bit
            elif row["exception_type"] == "2":
                masks[service] &= ~bit

    calendar = os.path.join(feed_dir, "calendar.txt")
    if os.path.exists(calendar):
        for row in read_csv(calendar):
            service = row["service_id"]
            masks.setdefault(service, 0)
            start = row["start_date"]
            end = row["end_date"]
            for bit, date in dates.items():
                if not (start <= date <= end):
                    continue
                weekday_index = datetime.datetime.strptime(date, "%Y%m%d").weekday()
                key = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"][weekday_index]
                if row.get(key) == "1":
                    masks[service] |= bit
    return masks


def trip_sequence(trip_id, stop_times):
    return [stop_id for _seq, stop_id, _arrival in sorted(stop_times.get(trip_id, []))]


def orientation_score(sequence, reference):
    """How much closer a trip is to the reference order than to its reverse.

    Negative means forward (direction 0), positive means reversed.
    """
    position = {stop_id: index for index, stop_id in enumerate(reference)}
    pairs = [(position[stop_id], index) for index, stop_id in enumerate(sequence)
             if stop_id in position]
    if len(pairs) < 2:
        return None
    reference_span = max(1, len(reference) - 1)
    trip_span = max(1, len(sequence) - 1)
    forward = sum((p / reference_span - i / trip_span) ** 2 for p, i in pairs)
    reverse = sum(((1 - p / reference_span) - i / trip_span) ** 2 for p, i in pairs)
    return forward - reverse


def derive_trip_directions(trips, stop_times, stops):
    """Fill GTFS direction_id when an operator leaves it blank.

    EAV rail and the Trenitalia feed publish no direction_id. Without this,
    both travel directions collapse into direction 0 and the line picker,
    arrival lookup and full-line geometry all see one incoherent direction.
    """
    by_route = defaultdict(list)
    for trip in trips.values():
        by_route[trip["route_id"]].append(trip)

    derived = {}
    for route_trips in by_route.values():
        sequences = {trip["trip_id"]: trip_sequence(trip["trip_id"], stop_times)
                     for trip in route_trips}
        known = {trip["direction"] for trip in route_trips if trip["direction"] in ("0", "1")}

        def span(trip):
            sequence = sequences[trip["trip_id"]]
            if len(sequence) < 2:
                return 0.0
            a = stops.get(sequence[0])
            b = stops.get(sequence[-1])
            if a is None or b is None:
                return 0.0
            return math.hypot(a["lat"] - b["lat"], a["lon"] - b["lon"])

        def best_reference(candidates):
            return max(candidates, key=lambda trip: (len(sequences[trip["trip_id"]]), span(trip)))

        if known:
            anchors = {}
            for direction in ("0", "1"):
                candidates = [trip for trip in route_trips if trip["direction"] == direction]
                if candidates:
                    anchors[direction] = sequences[best_reference(candidates)["trip_id"]]
            if "0" in anchors and "1" not in anchors:
                anchors["1"] = list(reversed(anchors["0"]))
            if "1" in anchors and "0" not in anchors:
                anchors["0"] = list(reversed(anchors["1"]))
        else:
            reference = best_reference(route_trips)
            anchors = {
                "0": sequences[reference["trip_id"]],
                "1": list(reversed(sequences[reference["trip_id"]])),
            }

        for trip in route_trips:
            if trip["direction"] in ("0", "1"):
                derived[trip["trip_id"]] = int(trip["direction"])
                continue
            sequence = sequences[trip["trip_id"]]
            if len(sequence) < 2:
                derived[trip["trip_id"]] = 0
                continue
            forward = orientation_score(sequence, anchors["0"])
            reverse = orientation_score(sequence, anchors["1"])
            if forward is None or reverse is None:
                # No shared stops: fall back to the nearest terminal.
                first = stops.get(sequence[0])
                anchor = stops.get(anchors["0"][0]) if anchors["0"] else None
                derived[trip["trip_id"]] = 0 if first and anchor and (
                    math.hypot(first["lat"] - anchor["lat"], first["lon"] - anchor["lon"]) < 0.01
                ) else 1
            else:
                derived[trip["trip_id"]] = 0 if forward <= reverse else 1
    return derived


def shape_candidates(points, latitude, longitude, max_metres=500):
    """Shape points within `max_metres` of a stop, as (index, squared metres)."""
    limit = (max_metres / 111_320.0) ** 2
    cos_lat = math.cos(math.radians(latitude))
    candidates = []
    for index, (point_lat, point_lon) in enumerate(points):
        dlat = point_lat - latitude
        dlon = (point_lon - longitude) * cos_lat
        squared = dlat * dlat + dlon * dlon
        if squared <= limit:
            candidates.append((index, squared * 111_320.0 * 111_320.0))
    return candidates


def monotonic_shape_indices(shape_id, entries, points, candidate_cache, max_metres=500):
    """Assign one shape point per stop, in trip order.

    GTFS stops and shape points are both ordered, but the nearest point to a
    stop is not necessarily on the pass the trip makes: a loop or a two-way
    street can put the nearest point before the previous stop. A greedy nearest
    assignment then draws a backwards loop. This Viterbi pass minimises stop
    distance plus a small index-gap penalty, so the chosen indices never
    decrease. A stop with no point within `max_metres` gets -1 instead of a
    wrong point.
    """
    gap_penalty = 25.0
    missing_penalty = 1_000_000.0

    candidates = []
    for stop_id, latitude, longitude in entries:
        key = (shape_id, stop_id)
        if key not in candidate_cache:
            candidate_cache[key] = shape_candidates(points, latitude, longitude, max_metres)
        candidates.append(candidate_cache[key])

    states = []
    for index, options in enumerate(candidates):
        if index == 0:
            current = [(shape_index, distance, -1) for shape_index, distance in options]
            if not current:
                current = [(-1, missing_penalty, -1)]
            states.append(current)
            continue

        current = []
        previous = states[-1]
        for shape_index, distance in options:
            best_cost = None
            best_previous = -1
            for previous_index, (last_shape, last_cost, _) in enumerate(previous):
                if last_shape > shape_index:
                    continue
                gap = 0.0 if last_shape < 0 else (shape_index - last_shape) * gap_penalty
                cost = last_cost + distance + gap
                if best_cost is None or cost < best_cost:
                    best_cost = cost
                    best_previous = previous_index
            if best_cost is not None:
                current.append((shape_index, best_cost, best_previous))

        # A stop can be missing from the shape; keep the best previous state so
        # later stops still get a monotonic assignment.
        best_skip = min(range(len(previous)), key=lambda i: previous[i][1])
        current.append((-1, previous[best_skip][1] + missing_penalty, best_skip))
        states.append(current)

    if not states:
        return []

    best_state = min(range(len(states[-1])), key=lambda i: states[-1][i][1])
    result = [0] * len(states)
    for position in range(len(states) - 1, -1, -1):
        shape_index, _cost, previous = states[position][best_state]
        result[position] = shape_index
        best_state = previous if previous >= 0 else 0
    return result


def build_feed(name, feed_dir, dates, options=None):
    options = options or {}
    allowed_stop_names = {value.strip().upper() for value in options.get("stop_names", [])}
    allowed_route_ids = set(options.get("route_ids", []))
    route_overrides = options.get("route_overrides", {})

    stops = {}
    for row in read_csv(os.path.join(feed_dir, "stops.txt")):
        try:
            lat = float(row["stop_lat"])
            lon = float(row["stop_lon"])
        except (KeyError, TypeError, ValueError):
            continue
        location_type = row.get("location_type", "") or "0"
        if location_type not in ("0", "1"):
            continue
        if not in_box(lat, lon):
            continue
        stop_name = row["stop_name"].strip()
        if allowed_stop_names and stop_name.upper() not in allowed_stop_names:
            continue
        stops[row["stop_id"]] = {
            "key": f"{name}:{row['stop_id']}",
            "name": stop_name,
            "lat": lat,
            "lon": lon,
        }

    routes = {}
    for row in read_csv(os.path.join(feed_dir, "routes.txt")):
        if allowed_route_ids and row["route_id"] not in allowed_route_ids:
            continue
        mode = MODE_BY_ROUTE_TYPE.get(int(row["route_type"]))
        if mode is None:
            continue
        entry = {
            "key": f"{name}:{row['route_id']}",
            "short": (row.get("route_short_name") or row["route_id"]).strip(),
            "long": (row.get("route_long_name") or "").strip(),
            "mode": mode,
            "color": (row.get("route_color") or "").strip(),
            "agency": name,
        }
        entry.update(route_overrides.get(row["route_id"], {}))
        routes[row["route_id"]] = entry

    trips = {}
    for row in read_csv(os.path.join(feed_dir, "trips.txt")):
        trips[row["trip_id"]] = {
            "trip_id": row["trip_id"],
            "route_id": row["route_id"],
            "service_id": row["service_id"],
            "direction": (row.get("direction_id") or "").strip(),
            "headsign": (row.get("trip_headsign") or "").strip(),
            "shape_id": (row.get("shape_id") or "").strip(),
        }

    stop_times = {}
    raw_stop_ids = defaultdict(set)
    for row in read_csv(os.path.join(feed_dir, "stop_times.txt")):
        raw_stop_ids[row["trip_id"]].add(row["stop_id"])
        stop = stops.get(row["stop_id"])
        if stop is None:
            continue
        arrival = parse_time(row.get("arrival_time")) or parse_time(row.get("departure_time"))
        if arrival is None:
            continue
        stop_times.setdefault(row["trip_id"], []).append(
            (int(row["stop_sequence"]), row["stop_id"], arrival)
        )

    shapes = {}
    shape_path = os.path.join(feed_dir, "shapes.txt")
    if os.path.exists(shape_path):
        raw_shapes = {}
        for row in read_csv(shape_path):
            raw_shapes.setdefault(row["shape_id"], []).append(
                (int(row["shape_pt_sequence"]), float(row["shape_pt_lat"]), float(row["shape_pt_lon"]))
            )
        for shape_id, points in raw_shapes.items():
            points.sort()
            shapes[shape_id] = [(lat, lon) for _, lat, lon in points]

    # Direction ids are optional in GTFS. EAV rail leaves both direction_id and
    # shape_id empty, and the Trenitalia feed leaves direction_id empty, so
    # derive the direction from each trip's stop order before dropping or
    # grouping anything.
    for trip_id, direction in derive_trip_directions(trips, stop_times, stops).items():
        trips[trip_id]["direction"] = direction

    service_masks = active_services_by_date(feed_dir, dates)

    kept_routes = set()
    kept_trips = {}

    for trip_id, trip in trips.items():
        route = routes.get(trip["route_id"])
        if route is None:
            continue
        if options.get("require_all_stops"):
            outside = raw_stop_ids.get(trip_id, set()) - set(stops)
            if outside:
                continue
        stops_for_trip = stop_times.get(trip_id)
        if not stops_for_trip:
            continue
        mask = service_masks.get(trip["service_id"], 0)
        if mask == 0:
            continue
        stops_for_trip.sort()
        inside = [(seq, stop_id, arrival) for seq, stop_id, arrival in stops_for_trip if stop_id in stops]
        if len(inside) < 2:
            continue
        kept_routes.add(trip["route_id"])
        kept_trips[trip_id] = (trip, inside, mask)

    # Drop any route that only had marginal trips after filtering.
    kept_trips = {
        trip_id: data
        for trip_id, data in kept_trips.items()
        if data[0]["route_id"] in kept_routes
    }

    # Snap every stop to the serving trip's shape in trip order. The result is
    # aligned with `inside`, so the output loop does not have to re-guess.
    shape_indices = {}
    candidate_cache = {}
    for trip_id, (trip, inside, _mask) in kept_trips.items():
        points = shapes.get(trip["shape_id"])
        if not points:
            continue
        entries = [
            (stop_id, stops[stop_id]["lat"], stops[stop_id]["lon"])
            for _seq, stop_id, _arrival in inside
        ]
        shape_indices[trip_id] = monotonic_shape_indices(
            trip["shape_id"], entries, points, candidate_cache
        )

    return {
        "name": name,
        "stops": stops,
        "routes": routes,
        "trips": kept_trips,
        "shapes": shapes,
        "shape_indices": shape_indices,
    }


def main():
    dates = representative_dates()
    feeds = []
    service_ends = {}
    for feed_config in FEEDS:
        name = feed_config["name"]
        path = os.path.join(FEED_DIR, feed_config["dir"])
        if not os.path.isdir(path):
            # The app is still built from the committed bundle; a missing
            # optional feed must not silently produce a bundle without it.
            sys.exit(f"Missing feed directory: {path}. Run scripts/fetch_feeds.sh first.")
        print(f"→ reading {name} feed…")
        feeds.append(build_feed(name, path, dates, feed_config))
        end = service_end(path)
        if end:
            service_ends[name] = end

    # Global dedupe of stops, routes and shapes.
    stop_index = {}
    route_index = {}
    shape_index = {}
    headsign_index = {}

    out_stops = []
    out_routes = []
    out_headsigns = []
    out_shapes = []
    out_trips = []

    # First pass: stops used by kept trips, and routes.
    used_stops = set()
    for feed in feeds:
        for trip, inside, _mask in feed["trips"].values():
            for _seq, stop_id, _arrival in inside:
                used_stops.add(stop_id)

    for feed in feeds:
        prefix = feed["name"]
        for stop_id, stop in sorted(feed["stops"].items()):
            if stop_id not in used_stops:
                continue
            stop_index[f"{prefix}:{stop_id}"] = len(out_stops)
            out_stops.append([
                stop["key"],
                stop["name"],
                round(stop["lat"], 5),
                round(stop["lon"], 5),
            ])

    # Route ids and shape ids only for trips that survived.
    used_routes = set()
    used_shapes = set()
    for feed in feeds:
        for trip, _inside, _mask in feed["trips"].values():
            used_routes.add(trip["route_id"])
            if trip["shape_id"] in feed["shapes"]:
                used_shapes.add((feed["name"], trip["shape_id"]))

    for feed in feeds:
        prefix = feed["name"]
        for route_id, route in sorted(feed["routes"].items()):
            if route_id not in used_routes:
                continue
            route_index[f"{prefix}:{route_id}"] = len(out_routes)
            out_routes.append([
                route["key"],
                route["short"],
                route["long"],
                route["mode"],
                route["color"],
                route["agency"],
            ])

    for feed in feeds:
        prefix = feed["name"]
        for shape_id, points in sorted(feed["shapes"].items()):
            if (prefix, shape_id) not in used_shapes:
                continue
            shape_index[(prefix, shape_id)] = len(out_shapes)
            # 5 decimals ≈ 1 m, plenty for a city map.
            out_shapes.append([[round(lat, 5), round(lon, 5)] for lat, lon in points])

    # Trips.
    for feed in feeds:
        prefix = feed["name"]
        for trip_id, (trip, inside, mask) in sorted(feed["trips"].items()):
            route_key = f"{prefix}:{trip['route_id']}"
            if route_key not in route_index:
                continue
            shape_key = (prefix, trip["shape_id"])
            shape_id = shape_index.get(shape_key, -1)
            assigned = feed["shape_indices"].get(trip_id)

            stop_entries = []
            for position, (_seq, stop_id, arrival) in enumerate(inside):
                stop_key = f"{prefix}:{stop_id}"
                if stop_key not in stop_index:
                    continue
                shape_point = -1
                if shape_id >= 0 and assigned is not None and position < len(assigned):
                    shape_point = assigned[position]
                stop_entries.append([stop_index[stop_key], arrival, shape_point])

            if len(stop_entries) < 2:
                continue

            headsign = trip["headsign"] or feed["routes"][trip["route_id"]]["long"]
            if headsign not in headsign_index:
                headsign_index[headsign] = len(out_headsigns)
                out_headsigns.append(headsign)

            out_trips.append([
                route_index[route_key],
                trip["direction"],
                headsign_index[headsign],
                shape_id,
                mask,
                stop_entries,
                trip_id,
            ])

    payload = {
        "generated": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "city": "Napoli",
        "profile_dates": {str(bit): date for bit, date in dates.items()},
        "bbox": list(BBOX),
        "stops": out_stops,
        "routes": out_routes,
        "headsigns": out_headsigns,
        "shapes": out_shapes,
        "trips": out_trips,
    }
    if service_ends:
        # Warn once the first operator's calendar runs out: after that the
        # bundle mixes refreshed and stale feeds.
        payload["service_end"] = min(service_ends.values())
        payload["service_ends"] = service_ends

    os.makedirs(os.path.dirname(OUT_PATH), exist_ok=True)
    with open(OUT_PATH, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False, separators=(",", ":"))

    # Apply the curated, rerunnable data-quality fixes from
    # Resources/route_overrides.json so a clean rebuild reproduces the bundle.
    overrides_path = os.path.join(ROOT, "Resources", "route_overrides.json")
    if os.path.exists(overrides_path):
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        import apply_route_overrides
        summary = apply_route_overrides.apply_overrides(OUT_PATH, overrides_path, FEED_DIR)
        print(f"→ applied route overrides: merged {summary['merged_duplicate_stops']} duplicate stops, "
              f"added {summary['added_stops']} stations/{summary['added_trips']} trips, "
              f"normalized {summary['normalized_headsigns']} headsigns, "
              f"rebuilt {len(summary['rebuilt_shapes'])} approximate shapes")

    size_mb = os.path.getsize(OUT_PATH) / (1024 * 1024)
    print(f"→ {summary['stops'] if os.path.exists(overrides_path) else len(out_stops)} stops, "
          f"{len(out_routes)} routes, {summary['trips'] if os.path.exists(overrides_path) else len(out_trips)} trips, "
          f"{summary['shapes'] if os.path.exists(overrides_path) else len(out_shapes)} shapes")
    print(f"→ wrote {OUT_PATH} ({size_mb:.1f} MB)")


if __name__ == "__main__":
    main()
