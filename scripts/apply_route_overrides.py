#!/usr/bin/env python3
"""Apply the curated fixes in Resources/route_overrides.json to the transit bundle.

This is the rerunnable preprocessing step for data-quality fixes. It never
edits napoli_transit.json by hand: the builder can call `apply_overrides`
after writing the bundle, and the script can be run directly on the committed
bundle to reproduce or audit every change.

What it does, deterministically:
- merges curated duplicate stop records and remaps trip stop references
- imports missing stations/real trips from a source GTFS feed for station
  completeness (e.g. the full 12-station Trenitalia Line 2)
- replaces empty or route-name headsigns with each trip's terminal stop
- records a dominant-pattern representative trip for directions where the
  longest trip is a rare branch variant
- rebuilds missing shapes from the stop sequence, densified and explicitly
  listed in `approximate_shapes`
- re-snaps stops left with shape index -1 to the nearest shape vertex
  inside their monotonic neighbours
- writes `direction_representatives` so the app and validator both read the
  same representative choice

Running the fixer again on an already-fixed bundle is a no-op that prints
zero changes.

Usage:
    python3 scripts/apply_route_overrides.py
    python3 scripts/apply_route_overrides.py --bundle path/to/napoli_transit.json
"""

import argparse
import csv
import json
import math
import os
import sys
from collections import Counter, defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_BUNDLE = os.path.join(ROOT, "Resources", "napoli_transit.json")
DEFAULT_OVERRIDES = os.path.join(ROOT, "Resources", "route_overrides.json")
DEFAULT_GTFS = os.path.join(ROOT, "GTFS")


def read_csv(path):
    with open(path, encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            yield row


def haversine(a, b):
    radius = 6_371_000.0
    lat1, lat2 = math.radians(a[0]), math.radians(b[0])
    dlat = lat2 - lat1
    dlon = math.radians(b[1] - a[1])
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * radius * math.asin(math.sqrt(min(1.0, h)))


def parse_time(value):
    if not value:
        return None
    parts = value.strip().split(":")
    if len(parts) != 3:
        return None
    try:
        hours, minutes, seconds = (int(part) for part in parts)
    except ValueError:
        return None
    return hours * 3600 + minutes * 60 + seconds


def densify_with_stop_positions(coords, max_segment_metres):
    """Polyline through coords, subdividing long legs; returns (points, stop_positions)."""
    points = []
    positions = []

    def append(point):
        rounded = [round(point[0], 5), round(point[1], 5)]
        if not points or points[-1] != rounded:
            points.append(rounded)
        return len(points) - 1

    for index, coord in enumerate(coords):
        if index == 0:
            positions.append(append(coord))
            continue
        start = coords[index - 1]
        distance = haversine(start, coord)
        steps = max(1, int(math.ceil(distance / max_segment_metres))) if max_segment_metres > 0 else 1
        for step in range(1, steps + 1):
            t = step / steps
            point = (
                start[0] + (coord[0] - start[0]) * t,
                start[1] + (coord[1] - start[1]) * t,
            )
            position = append(point)
            if step == steps:
                positions.append(position)
    return points, positions


def route_key_index(routes, key, short=None):
    for index, route in enumerate(routes):
        if route[0] != key:
            continue
        if short is not None and route[1].strip().casefold() != short.strip().casefold():
            continue
        return index
    raise ValueError(f"route {key!r} ({short!r}) not found in bundle")


def merge_duplicate_stops(data, merges):
    stops = data["stops"]
    trips = data["trips"]
    key_to_index = {stop[0]: index for index, stop in enumerate(stops)}
    removed = set()
    for entry in merges:
        alias = key_to_index.get(entry["alias"])
        canonical = key_to_index.get(entry["canonical"])
        if alias is None and canonical is not None:
            # Already merged on an earlier run; keep the fixer idempotent.
            continue
        if alias is None or canonical is None:
            raise ValueError(f"duplicate stop merge target missing: {entry}")
        if alias == canonical:
            continue
        for trip in trips:
            for stop_entry in trip[5]:
                if stop_entry[0] == alias:
                    stop_entry[0] = canonical
        removed.add(alias)
    if not removed:
        return 0

    old_to_new = {}
    new_stops = []
    for old_index, stop in enumerate(stops):
        if old_index in removed:
            continue
        old_to_new[old_index] = len(new_stops)
        new_stops.append(stop)
    for trip in trips:
        seen = set()
        for stop_entry in trip[5]:
            stop_entry[0] = old_to_new[stop_entry[0]]
            if stop_entry[0] in seen:
                raise ValueError(
                    f"merging duplicate stops produced a repeated stop in trip {trip[6]}"
                )
            seen.add(stop_entry[0])
    data["stops"] = new_stops
    return len(removed)


def normalize_headsigns(data):
    routes = data["routes"]
    stops = data["stops"]
    headsigns = data["headsigns"]
    headsign_index = {}
    for index, text in enumerate(headsigns):
        headsign_index.setdefault(text.strip().casefold(), index)

    def lookup(text):
        key = text.strip().casefold()
        if key not in headsign_index:
            headsign_index[key] = len(headsigns)
            headsigns.append(text.strip())
        return headsign_index[key]

    changed = 0
    for trip in data["trips"]:
        route = routes[trip[0]]
        route_names = {
            route[1].strip().casefold(),
            route[2].strip().casefold(),
        }
        route_names.discard("")
        current = headsigns[trip[2]] if 0 <= trip[2] < len(headsigns) else ""
        current_key = current.strip().casefold()
        if not current_key or current_key in route_names:
            last_stop = stops[trip[5][-1][0]]
            trip[2] = lookup(last_stop[1])
            changed += 1
    return changed


def dominant_pattern_index(trips):
    """Index (in trips) of the most-used (shape, stop sequence) pattern.

    Ties prefer the pattern with more stops, then the lexicographically first
    trip id, so reruns are deterministic.
    """
    groups = defaultdict(list)
    for trip in trips:
        signature = (trip[3], tuple(entry[0] for entry in trip[5]))
        groups[signature].append(trip)
    best_signature = None
    best_rank = None
    for signature, members in groups.items():
        rank = (len(members), len(signature[1]), min(trip[6] for trip in members))
        if best_rank is None or rank[:2] > best_rank[:2] or (
            rank[:2] == best_rank[:2] and rank[2] < best_rank[2]
        ):
            best_signature, best_rank = signature, rank
    return best_signature, groups[best_signature]


def apply_direction_representatives(data, entries):
    if not entries:
        return {}
    routes = data["routes"]
    trips = data["trips"]
    by_route_direction = defaultdict(list)
    for trip in trips:
        by_route_direction[(trip[0], trip[1])].append(trip)

    representatives = {}
    for entry in entries:
        route_index = route_key_index(routes, entry["route_key"], entry.get("short"))
        direction = int(entry["direction"])
        candidates = by_route_direction.get((route_index, direction), [])
        if not candidates:
            raise ValueError(f"direction {route_index}-{direction} has no trips")
        policy = entry.get("policy", "dominant_pattern")
        if policy in ("longest_pattern", "full_station_coverage"):
            chosen = sorted(candidates, key=lambda trip: (-len(trip[5]), trip[6]))[0]
        elif policy == "dominant_pattern":
            _signature, members = dominant_pattern_index(candidates)
            chosen = min(members, key=lambda trip: trip[6])
        else:
            raise ValueError(f"unknown direction representative policy {policy!r}")
        representatives[f"{route_index}-{direction}"] = chosen[6]
    data["direction_representatives"] = representatives
    return representatives


def load_source_feed(feed_dir):
    stops = {}
    for row in read_csv(os.path.join(feed_dir, "stops.txt")):
        try:
            lat, lon = float(row["stop_lat"]), float(row["stop_lon"])
        except (KeyError, TypeError, ValueError):
            continue
        stops[row["stop_id"]] = {
            "name": row["stop_name"].strip(),
            "lat": lat,
            "lon": lon,
        }
    shapes = defaultdict(list)
    shape_path = os.path.join(feed_dir, "shapes.txt")
    if os.path.exists(shape_path):
        for row in read_csv(shape_path):
            try:
                shapes[row["shape_id"]].append((
                    int(row["shape_pt_sequence"]),
                    float(row["shape_pt_lat"]),
                    float(row["shape_pt_lon"]),
                ))
            except (KeyError, TypeError, ValueError):
                continue
    for shape_id in shapes:
        shapes[shape_id].sort()
        shapes[shape_id] = [(lat, lon) for _seq, lat, lon in shapes[shape_id]]
    return stops, shapes


def add_station_completeness(data, configs, gtfs_dir):
    if not configs:
        return {"stops": 0, "trips": 0, "shapes": 0}
    import build_transit_data as builder

    routes = data["routes"]
    stops = data["stops"]
    trips = data["trips"]
    headsigns = data["headsigns"]
    shapes = data["shapes"]
    profile_dates = {int(bit): date for bit, date in data["profile_dates"].items()}
    existing_trip_ids = {trip[6] for trip in trips}
    stop_by_key = {stop[0]: index for index, stop in enumerate(stops)}
    headsign_by_text = {}
    for index, text in enumerate(headsigns):
        headsign_by_text.setdefault(text.strip(), index)

    added_stops = added_trips = added_shapes = 0
    for config in configs:
        route_index = route_key_index(routes, config["route_key"], config.get("short"))
        if route_index >= len(routes):
            raise ValueError("route index out of range")
        required_names = [name.strip() for name in config["required_stations"]]
        allowed = {name.casefold() for name in required_names}
        prefix = config.get("stop_key_prefix", "TRENITALIA")
        feed_dir = os.path.join(gtfs_dir, config["source_feed"])
        raw_stops, raw_shapes = load_source_feed(feed_dir)
        active_masks = builder.active_services_by_date(feed_dir, profile_dates)

        raw_trips = {}
        for row in read_csv(os.path.join(feed_dir, "trips.txt")):
            if row.get("route_id") == config["source_route_id"]:
                raw_trips[row["trip_id"]] = row
        raw_stop_times = defaultdict(list)
        for row in read_csv(os.path.join(feed_dir, "stop_times.txt")):
            if row["trip_id"] in raw_trips:
                raw_stop_times[row["trip_id"]].append(row)
        raw_trip_ids = {row["trip_id"] for row in raw_trips.values()}
        raw_stop_times = {tid: rows for tid, rows in raw_stop_times.items() if tid in raw_trip_ids}

        # Existing direction reference stop sequences for orientation scoring.
        existing_by_direction = defaultdict(list)
        for trip in trips:
            if trip[0] == route_index:
                existing_by_direction[trip[1]].append(trip)
        direction_references = {}
        for direction in (0, 1):
            candidates = existing_by_direction.get(direction, [])
            if candidates:
                rep = max(candidates, key=lambda trip: len(trip[5]))
                direction_references[direction] = [stops[entry[0]][0] for entry in rep[5]]

        feed_shape_cache = {}
        shape_cache = {}

        for trip_id in sorted(raw_trip_ids):
            if trip_id in existing_trip_ids:
                continue
            raw_trip = raw_trips[trip_id]
            rows = sorted(raw_stop_times.get(trip_id, []), key=lambda row: int(row["stop_sequence"]))
            if len(rows) < 2:
                continue
            names = [raw_stops[row["stop_id"]]["name"].casefold() for row in rows if row["stop_id"] in raw_stops]
            if len(names) != len(rows) or not set(names).issubset(allowed):
                continue
            if config.get("only_trips_serving_all_required", True) and set(names) != allowed:
                continue

            stop_entries = []
            stop_keys = []
            for row in rows:
                raw_stop = raw_stops[row["stop_id"]]
                key = f"{prefix}:{row['stop_id']}"
                stop_keys.append(key)
                if key not in stop_by_key:
                    stop_by_key[key] = len(stops)
                    stops.append([
                        key,
                        raw_stop["name"],
                        round(raw_stop["lat"], 5),
                        round(raw_stop["lon"], 5),
                    ])
                    added_stops += 1
                arrival = parse_time(row.get("arrival_time")) or parse_time(row.get("departure_time"))
                if arrival is None:
                    continue
                stop_entries.append([stop_by_key[key], arrival, -1])
            if len(stop_entries) != len(rows):
                continue

            shape_id = (raw_trip.get("shape_id") or "").strip()
            if shape_id and shape_id not in raw_shapes:
                shape_id = ""
            if shape_id:
                if shape_id not in feed_shape_cache:
                    feed_shape_cache[shape_id] = [
                        [round(lat, 5), round(lon, 5)] for lat, lon in raw_shapes[shape_id]
                    ]
                if shape_id not in shape_cache:
                    shape_cache[shape_id] = len(shapes)
                    shapes.append(feed_shape_cache[shape_id])
                    added_shapes += 1
                bundle_shape_index = shape_cache[shape_id]
                points = feed_shape_cache[shape_id]
                entries_for_snap = [
                    (row["stop_id"], raw_stops[row["stop_id"]]["lat"], raw_stops[row["stop_id"]]["lon"])
                    for row in rows
                ]
                assigned = builder.monotonic_shape_indices(
                    shape_id, entries_for_snap, points, {}, max_metres=500
                )
                for entry, shape_point in zip(stop_entries, assigned):
                    entry[2] = shape_point
            else:
                bundle_shape_index = -1

            # Direction from the trip's own stop order against existing anchors.
            direction = 0
            scores = {}
            for candidate_direction, reference in direction_references.items():
                score = builder.orientation_score(stop_keys, reference)
                if score is not None:
                    scores[candidate_direction] = score
            if scores:
                direction = min(scores, key=lambda key: scores[key])

            raw_headsign = (raw_trip.get("trip_headsign") or "").strip()
            if raw_headsign not in headsign_by_text:
                headsign_by_text[raw_headsign] = len(headsigns)
                headsigns.append(raw_headsign)
            mask = active_masks.get(raw_trip["service_id"], 0)
            trips.append([
                route_index,
                direction,
                headsign_by_text[raw_headsign],
                bundle_shape_index,
                mask,
                stop_entries,
                trip_id,
            ])
            added_trips += 1

    return {"stops": added_stops, "trips": added_trips, "shapes": added_shapes}


def resnap_unassigned_stops(data, config):
    """Give `-1` stop snaps a real shape vertex when one is close by.

    The builder only looks at shape *vertices* within 500 m. Sparse GTFS
    shapes can leave a stop in the middle of a 1 km straight segment: the
    stop is metres from the drawn line, but no vertex is near enough, so its
    snap becomes -1. Re-snap only those missing entries, within the nearest
    already-assigned neighbours so the trip order stays monotonic.
    """
    if not config:
        return {"changed": 0, "remaining": 0}
    max_metres = float(config.get("max_vertex_metres", 1000))
    stops = data["stops"]
    shapes = data["shapes"]
    changed = remaining = 0

    for trip in data["trips"]:
        shape_index = trip[3]
        if not (0 <= shape_index < len(shapes)):
            continue
        entries = trip[5]
        if all(entry[2] >= 0 for entry in entries):
            continue
        points = shapes[shape_index]
        count = len(entries)
        previous = [-1] * count
        last = -1
        for index, entry in enumerate(entries):
            if entry[2] >= 0:
                last = entry[2]
            previous[index] = last
        following = [-1] * count
        upcoming = -1
        for index in range(count - 1, -1, -1):
            if entries[index][2] >= 0:
                upcoming = entries[index][2]
            following[index] = upcoming

        for index, entry in enumerate(entries):
            if entry[2] >= 0:
                continue
            low = max(0, previous[index])
            high = following[index] if following[index] >= 0 else len(points) - 1
            high = min(high, len(points) - 1)
            if low > high:
                remaining += 1
                continue
            stop = stops[entry[0]]
            best = None
            for vertex in range(low, high + 1):
                distance = haversine((stop[2], stop[3]), points[vertex])
                if distance <= max_metres and (best is None or distance < best[0]):
                    best = (distance, vertex)
            if best is None:
                remaining += 1
                continue
            entry[2] = best[1]
            changed += 1
    return {"changed": changed, "remaining": remaining}


def rebuild_missing_shapes(data, config):
    if not config:
        return []
    agencies = {value.casefold() for value in config.get("agencies", [])}
    modes = {value.casefold() for value in config.get("modes", [])}
    max_segment = float(config.get("max_segment_metres", 150))
    approximate = bool(config.get("approximate", True))

    routes = data["routes"]
    stops = data["stops"]
    trips = data["trips"]
    shapes = data["shapes"]
    by_route_direction = defaultdict(list)
    for trip in trips:
        by_route_direction[(trip[0], trip[1])].append(trip)

    approximate_indices = set(data.get("approximate_shapes", []))
    rebuilt = []
    for route_index, route in enumerate(routes):
        if route[5].casefold() not in agencies or route[3].casefold() not in modes:
            continue
        directions = sorted({trip[1] for trip in trips if trip[0] == route_index})
        for direction in directions:
            candidates = by_route_direction[(route_index, direction)]
            if not candidates:
                continue
            if all(
                0 <= trip[3] < len(shapes) and len(shapes[trip[3]]) >= 2
                for trip in candidates
            ):
                continue
            # Base corridor = longest stop pattern, ties by most runs.
            groups = defaultdict(list)
            for trip in candidates:
                groups[tuple(entry[0] for entry in trip[5])].append(trip)
            base_sequence = max(
                groups,
                key=lambda seq: (len(seq), len(groups[seq]), tuple(
                    min(trip[6] for trip in groups[seq])
                )),
            )
            base_stops = list(base_sequence)
            coords = [(stops[stop_index][2], stops[stop_index][3]) for stop_index in base_stops]
            path, positions = densify_with_stop_positions(coords, max_segment)
            if len(path) < 2:
                continue
            new_shape_index = len(shapes)
            shapes.append(path)
            if approximate:
                approximate_indices.add(new_shape_index)
            position_by_stop = dict(zip(base_stops, positions))
            rebuilt.append({
                "route": route[0],
                "short": route[1],
                "direction": direction,
                "shape_index": new_shape_index,
                "points": len(path),
                "stops": len(base_stops),
            })

            for trip in candidates:
                trip[3] = new_shape_index
                cursor = 0
                for entry in trip[5]:
                    stop_index = entry[0]
                    if stop_index in position_by_stop:
                        position = position_by_stop[stop_index]
                        entry[2] = position
                        cursor = max(cursor, position)
                    else:
                        stop = stops[stop_index]
                        best_index = cursor
                        best_distance = None
                        for index in range(cursor, len(path)):
                            distance = haversine(
                                (stop[2], stop[3]), (path[index][0], path[index][1])
                            )
                            if best_distance is None or distance < best_distance:
                                best_distance = distance
                                best_index = index
                        entry[2] = best_index
                        cursor = best_index

    if approximate_indices:
        data["approximate_shapes"] = sorted(approximate_indices)
    return rebuilt


def apply_overrides(bundle_path=DEFAULT_BUNDLE, overrides_path=DEFAULT_OVERRIDES, gtfs_dir=DEFAULT_GTFS):
    with open(bundle_path, encoding="utf-8") as handle:
        data = json.load(handle)
    with open(overrides_path, encoding="utf-8") as handle:
        overrides = json.load(handle)

    merged = merge_duplicate_stops(data, overrides.get("duplicate_stop_merges", []))
    added = add_station_completeness(data, overrides.get("station_completeness", []), gtfs_dir)
    normalized = normalize_headsigns(data)
    if overrides.get("headsign_normalization", {}).get("replace_empty_or_route_name", True) is False:
        raise ValueError("replace_empty_or_route_name: false is not supported by the fixer")
    representatives = apply_direction_representatives(
        data, overrides.get("direction_representatives", [])
    )
    resnapped = resnap_unassigned_stops(data, overrides.get("resnap_unassigned_stops"))
    rebuilt = rebuild_missing_shapes(data, overrides.get("rebuild_missing_shapes"))

    with open(bundle_path, "w", encoding="utf-8") as handle:
        json.dump(data, handle, ensure_ascii=False, separators=(",", ":"))

    summary = {
        "bundle": bundle_path,
        "merged_duplicate_stops": merged,
        "added_stops": added["stops"],
        "added_trips": added["trips"],
        "added_shapes": added["shapes"],
        "normalized_headsigns": normalized,
        "direction_representatives": representatives,
        "resnapped_stops": resnapped,
        "rebuilt_shapes": rebuilt,
        "approximate_shapes": len(data.get("approximate_shapes", [])),
        "stops": len(data["stops"]),
        "routes": len(data["routes"]),
        "trips": len(data["trips"]),
        "shapes": len(data["shapes"]),
        "headsigns": len(data["headsigns"]),
    }
    return summary


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", default=DEFAULT_BUNDLE)
    parser.add_argument("--overrides", default=DEFAULT_OVERRIDES)
    parser.add_argument("--gtfs", default=DEFAULT_GTFS)
    args = parser.parse_args(argv)
    if ROOT not in sys.path:
        sys.path.insert(0, os.path.join(ROOT, "scripts"))
    summary = apply_overrides(args.bundle, args.overrides, args.gtfs)
    print(f"→ merged duplicate stops: {summary['merged_duplicate_stops']}")
    print(f"→ station completeness added: {summary['added_stops']} stops, "
          f"{summary['added_trips']} trips, {summary['added_shapes']} shapes")
    print(f"→ normalized headsigns: {summary['normalized_headsigns']} trips")
    print(f"→ direction representatives: {summary['direction_representatives']}")
    print(f"→ re-snapped missing stop shape indices: {summary['resnapped_stops']['changed']} "
          f"(unresolved {summary['resnapped_stops']['remaining']})")
    print(f"→ rebuilt approximate shapes: {len(summary['rebuilt_shapes'])} "
          f"(marked {summary['approximate_shapes']} total approximate)")
    print(f"→ {summary['stops']} stops, {summary['routes']} routes, "
          f"{summary['trips']} trips, {summary['shapes']} shapes, "
          f"{summary['headsigns']} headsigns")
    print(f"→ wrote {summary['bundle']}")


if __name__ == "__main__":
    main()
