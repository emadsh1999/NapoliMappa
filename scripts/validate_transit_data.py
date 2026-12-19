#!/usr/bin/env python3
"""Validate the bundled Napoli transit data for route/geometry quality.

The validator is deliberately independent from the app and from the builder:
it reads the committed `Resources/napoli_transit.json` (or any other bundle)
and mirrors the geometry/headsign rules that `TransitStore` applies at runtime.
Every finding names the route, direction, issue and the fix that was (or
should be) applied.

Checks
------
- duplicate stop records, unserved stops, invalid references, repeated stops
- missing / backward / out-of-range stop shape snaps
- directions drawn from a stop polyline instead of a real shape
- displayed shapes with too few points or suspicious jumps
- identical or reversed direction geometry, same start/end for both directions
- rare branch variants chosen as a direction's representative
- empty, route-name or wrong-terminal headsigns
- rail routes missing a station-layer station, including the configured
  Line 2 station set
- approximate-shape metadata consistency

Usage
-----
    python3 scripts/validate_transit_data.py
    python3 scripts/validate_transit_data.py --json
    python3 scripts/validate_transit_data.py --bundle /tmp/before.json --strict

Exit code is 1 when any error is found, 0 otherwise. `--strict` also fails on
warnings. Info findings (documented exceptions such as out-of-bbox terminals,
short elevator shuttles or variant branches) never fail the run.
"""

import argparse
import collections
import json
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_BUNDLE = os.path.join(ROOT, "Resources", "napoli_transit.json")
DEFAULT_OVERRIDES = os.path.join(ROOT, "Resources", "route_overrides.json")

RAIL_LIKE_MODES = {"metro", "rail", "funicular", "tram"}
STOP_SHAPE_LIMIT_METRES = 150.0
ENDPOINT_LIMIT_METRES = 250.0
SPARSE_SEGMENT_METRES = 1000.0
TELEPORT_SEGMENT_METRES = 5000.0
APPROXIMATE_SEGMENT_METRES = 250.0
MIN_SHAPE_POINTS = 10
SHORT_SHUTTLE_MAX_STOPS = 3
SHORT_SHUTTLE_MAX_METRES = 500.0
STATION_GROUP_METRES = 60.0
DUPLICATE_COORDINATE_DECIMALS = 4


# MARK: - Geometry

def haversine(a, b):
    radius = 6_371_000.0
    lat1, lat2 = math.radians(a[0]), math.radians(b[0])
    dlat = lat2 - lat1
    dlon = math.radians(b[1] - a[1])
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * radius * math.asin(math.sqrt(min(1.0, h)))


def distance_to_segment(point, start, end):
    metres_per_degree_longitude = 111_320.0 * math.cos(math.radians(point[0]))

    def project(coordinate):
        return (
            (coordinate[1] - point[1]) * metres_per_degree_longitude,
            (coordinate[0] - point[0]) * 111_320.0,
        )

    ax, ay = project(start)
    bx, by = project(end)
    dx, dy = bx - ax, by - ay
    if dx == 0 and dy == 0:
        return math.hypot(ax, ay)
    t = max(0.0, min(1.0, -(ax * dx + ay * dy) / (dx * dx + dy * dy)))
    return math.hypot(ax + t * dx, ay + t * dy)


def distance_to_polyline(point, polyline):
    if not polyline:
        return math.inf
    if len(polyline) == 1:
        return haversine(point, polyline[0])
    return min(
        distance_to_segment(point, start, end)
        for start, end in zip(polyline, polyline[1:])
    )


def polyline_length(polyline):
    return sum(haversine(a, b) for a, b in zip(polyline, polyline[1:]))


def shape_slice(trip, shapes):
    """Exact copy of `TransitStore.shapeSlice` semantics.

    Returns `(points, reason)`. `points` is empty when the slice is unusable.
    """
    shape_index = trip[3]
    if shape_index < 0:
        return [], "missing_shape"
    if shape_index >= len(shapes):
        return [], "shape_out_of_range"
    points = shapes[shape_index]
    if not points:
        return [], "empty_shape"
    first = -1
    last = -1
    for entry in trip[5]:
        point_index = entry[2]
        if point_index < 0:
            continue
        if point_index >= len(points):
            return [], "shape_point_out_of_range"
        if first < 0:
            first = point_index
        elif point_index < last:
            return [], "backward_shape_index"
        last = point_index
    if first < 0:
        return [], "no_snapped_stops"
    if last < first:
        return [], "bad_slice"
    return points[first:last + 1], None


def full_line_shape(trip, stops, shapes):
    sliced, reason = shape_slice(trip, shapes)
    if len(sliced) >= 2:
        return sliced, None
    fallback = [(stops[entry[0]][2], stops[entry[0]][3]) for entry in trip[5]]
    return fallback, reason or "short_slice"


def pattern_key(trip):
    return (trip[3], tuple(entry[0] for entry in trip[5]))


def normalized_name(value):
    return " ".join((value or "").strip().casefold().split())


def is_route_name(headsign, route):
    text = normalized_name(headsign)
    if not text:
        return True
    return text in {normalized_name(route[1]), normalized_name(route[2])}


# MARK: - Directions (mirrors TransitStore.buildDirections)

def build_directions(data):
    stops = data["stops"]
    routes = data["routes"]
    headsigns = data["headsigns"]
    shapes = data["shapes"]
    trips = data["trips"]
    override = data.get("direction_representatives", {})

    grouped = collections.defaultdict(list)
    for trip in trips:
        grouped[(trip[0], trip[1])].append(trip)

    by_external = {}
    for trip in trips:
        if trip[6]:
            by_external[trip[6]] = trip

    directions = {}
    for (route_index, direction), candidates in sorted(grouped.items()):
        key = f"{route_index}-{direction}"
        representative = by_external.get(override.get(key, ""))
        if representative is None or representative not in candidates:
            representative = max(candidates, key=lambda trip: len(trip[5]))
        shape, fallback_reason = full_line_shape(representative, stops, shapes)

        headsign = headsigns[representative[2]] if representative[2] < len(headsigns) else ""
        if is_route_name(headsign, routes[route_index]):
            counts = collections.Counter(trip[5][-1][0] for trip in candidates)
            best = None
            best_count = -1
            for trip in candidates:
                stop_index = trip[5][-1][0]
                count = counts[stop_index]
                if count > best_count:
                    best_count = count
                    best = stop_index
            headsign = stops[best][1] if best is not None else routes[route_index][2]

        directions[(route_index, direction)] = {
            "key": key,
            "route_index": route_index,
            "direction": direction,
            "representative": representative,
            "candidates": candidates,
            "shape": shape,
            "fallback_reason": fallback_reason,
            "headsign": headsign,
            "stop_indices": [entry[0] for entry in representative[5]],
            "pattern_counts": collections.Counter(pattern_key(trip) for trip in candidates),
        }
    return directions


def representative_pattern_count(direction):
    return direction["pattern_counts"][pattern_key(direction["representative"])]


def is_short_shuttle(direction, stops):
    stop_count = len(direction["representative"][5])
    length = polyline_length(direction["shape"])
    return stop_count <= SHORT_SHUTTLE_MAX_STOPS and length <= SHORT_SHUTTLE_MAX_METRES


# MARK: - Stations (mirrors StationLayout.stations)

def build_stations(data, tolerance=STATION_GROUP_METRES):
    stops = data["stops"]
    routes = data["routes"]
    trips = data["trips"]

    stop_routes = collections.defaultdict(set)
    for trip in trips:
        for entry in trip[5]:
            stop_routes[entry[0]].add(trip[0])

    rail_stops = [
        index for index in range(len(stops))
        if any(routes[route_index][3] in RAIL_LIKE_MODES for route_index in stop_routes[index])
    ]
    parent = list(range(len(stops)))

    def find(value):
        root = value
        while parent[root] != root:
            root = parent[root]
        while parent[value] != value:
            next_value = parent[value]
            parent[value] = root
            value = next_value
        return root

    def join(a, b):
        root_a, root_b = find(a), find(b)
        if root_a != root_b:
            parent[root_a] = root_b

    for offset, a in enumerate(rail_stops):
        for b in rail_stops[offset + 1:]:
            if haversine((stops[a][2], stops[a][3]), (stops[b][2], stops[b][3])) <= tolerance:
                join(a, b)

    groups = collections.defaultdict(list)
    for index in rail_stops:
        groups[find(index)].append(index)

    stations = []
    for members in groups.values():
        members.sort()
        lines = set()
        for stop_index in members:
            for route_index in stop_routes[stop_index]:
                route = routes[route_index]
                if route[3] in RAIL_LIKE_MODES:
                    lines.add((route_index, route[1]))
        stations.append({
            "id": f"station-{members[0]}",
            "stop_indices": members,
            "lines": sorted(lines),
        })
    stations.sort(key=lambda station: station["stop_indices"][0])
    return rail_stops, stations


# MARK: - Validation

def validate_bundle(data, overrides=None, config=None):
    overrides = overrides or {}
    config = config or {}
    stop_limit = float(config.get("stop_shape_limit_metres", STOP_SHAPE_LIMIT_METRES))
    sparse_limit = float(config.get("sparse_segment_metres", SPARSE_SEGMENT_METRES))
    teleport_limit = float(config.get("teleport_segment_metres", TELEPORT_SEGMENT_METRES))
    approximate_limit = float(config.get("approximate_segment_metres", APPROXIMATE_SEGMENT_METRES))
    min_shape_points = int(config.get("min_shape_points", MIN_SHAPE_POINTS))

    stops = data["stops"]
    routes = data["routes"]
    headsigns = data["headsigns"]
    shapes = data["shapes"]
    trips = data["trips"]
    approximate = set(data.get("approximate_shapes", []))
    findings = []

    def add(severity, code, message, fix, route_index=None, direction=None, details=None):
        finding = {
            "severity": severity,
            "code": code,
            "message": message,
            "fix": fix,
            "details": details or {},
        }
        if route_index is not None and 0 <= route_index < len(routes):
            route = routes[route_index]
            finding.update({
                "route_index": route_index,
                "short_name": route[1],
                "mode": route[3],
                "agency": route[5],
            })
        if direction is not None:
            finding["direction"] = direction
        findings.append(finding)

    # Basic references and duplicate/unserved stops.
    served = set()
    invalid_reference = 0
    repeated = collections.Counter()
    for trip in trips:
        sequence = []
        for entry in trip[5]:
            stop_index = entry[0]
            if not (0 <= stop_index < len(stops)):
                invalid_reference += 1
                continue
            sequence.append(stop_index)
            served.add(stop_index)
        if len(sequence) != len(set(sequence)):
            repeated[(trip[0], trip[1])] += 1
    if invalid_reference:
        add("error", "invalid_stop_reference",
            f"{invalid_reference} trip stop entries point outside the stop table",
            "Fix the builder stop mapping; re-run scripts/build_transit_data.py.")
    for (route_index, direction), count in sorted(repeated.items()):
        add("error", "trip_repeats_stop",
            f"{count} trips visit the same stop index twice",
            "Remove the repeated stop from the source trip or merge the duplicated stop records.",
            route_index, direction, {"trips": count})
    unserved = [index for index in range(len(stops)) if index not in served]
    if unserved:
        add("error", "unserved_stop",
            f"{len(unserved)} stops are not served by any trip",
            "Drop the stop from the bundle or restore the trip that serves it.",
            details={"stop_ids": [stops[index][0] for index in unserved[:20]], "count": len(unserved)})

    # Duplicate stop records: same name and the same 4-decimal coordinate cell.
    groups = collections.defaultdict(list)
    for index, stop in enumerate(stops):
        key = (
            normalized_name(stop[1]),
            round(stop[2], DUPLICATE_COORDINATE_DECIMALS),
            round(stop[3], DUPLICATE_COORDINATE_DECIMALS),
        )
        groups[key].append(index)
    for members in groups.values():
        if len(members) < 2:
            continue
        for offset, first in enumerate(members):
            for second in members[offset + 1:]:
                a, b = stops[first], stops[second]
                distance = haversine((a[2], a[3]), (b[2], b[3]))
                add("error", "duplicate_stop_record",
                    f"stops {a[0]} and {b[0]} are both {a[1]!r} within {distance:.1f} m",
                    "Merge one record into the other through duplicate_stop_merges in Resources/route_overrides.json, or document why they are distinct platforms.",
                    details={"stop_ids": [a[0], b[0]], "name": a[1], "metres": round(distance, 1)})

    # Stop shape snaps and trip shape coverage.
    missing_snaps = collections.Counter()
    invalid_snaps = collections.Counter()
    missing_trip_shapes = collections.Counter()
    for trip in trips:
        route_index, direction = trip[0], trip[1]
        shape_index = trip[3]
        if shape_index < 0:
            if any(entry[2] >= 0 for entry in trip[5]):
                invalid_snaps[(route_index, direction)] += 1
            missing_trip_shapes[(route_index, direction)] += 1
            continue
        if shape_index >= len(shapes):
            invalid_snaps[(route_index, direction)] += 1
            continue
        points = shapes[shape_index]
        last = -1
        for entry in trip[5]:
            point_index = entry[2]
            if point_index < 0:
                missing_snaps[(route_index, direction, entry[0])] += 1
                continue
            if point_index >= len(points) or point_index < last:
                invalid_snaps[(route_index, direction)] += 1
                break
            last = point_index
    for (route_index, direction), count in sorted(invalid_snaps.items()):
        add("error", "invalid_stop_shape_snap",
            f"{count} trips have an out-of-range or backward stop shape index",
            "Re-run the builder; monotonic shape assignment is broken for this direction.",
            route_index, direction, {"trips": count})
    for (route_index, direction, stop_index), count in sorted(missing_snaps.items()):
        stop = stops[stop_index]
        add("warning", "missing_stop_shape_snap",
            f"{count} stop entries for {stop[1]!r} have shape index -1",
            "Re-snap the missing entries with resnap_unassigned_stops in Resources/route_overrides.json (or the builder).",
            route_index, direction,
            {"stop_id": stop[0], "stop": stop[1], "entries": count})
    for (route_index, direction), count in sorted(missing_trip_shapes.items()):
        add("warning", "trip_missing_shape",
            f"{count} trips have no shape geometry (shape index -1)",
            "Add official shapes or rebuild the fallback with rebuild_missing_shapes in Resources/route_overrides.json.",
            route_index, direction, {"trips": count})

    directions = build_directions(data)
    override_policies = {}
    for entry in overrides.get("direction_representatives", []):
        for index, route in enumerate(routes):
            if route[0] != entry.get("route_key"):
                continue
            if entry.get("short") is not None and normalized_name(route[1]) != normalized_name(entry["short"]):
                continue
            override_policies[f"{index}-{int(entry['direction'])}"] = entry.get("policy", "dominant_pattern")
            break
    for key, direction in sorted(directions.items()):
        route_index, direction_number = key
        representative = direction["representative"]
        shape = direction["shape"]
        route = routes[route_index]
        stop_count = len(representative[5])
        length = polyline_length(shape)

        if direction["fallback_reason"]:
            add("error", "direction_fallback_geometry",
                f"direction is drawn from the {stop_count}-stop polyline, not a shape ({direction['fallback_reason']})",
                "Assign a real shape or rebuild an approximate shape through rebuild_missing_shapes in Resources/route_overrides.json.",
                route_index, direction_number,
                {"reason": direction["fallback_reason"], "stops": stop_count})

        if len(shape) < 2:
            add("error", "direction_missing_geometry",
                "direction has no usable geometry at all",
                "Fix the direction's trips and shape assignment.",
                route_index, direction_number, {"stops": stop_count})
        elif len(shape) < min_shape_points:
            if is_short_shuttle(direction, stops):
                add("info", "short_shuttle_shape",
                    f"short shuttle keeps {len(shape)} shape points over {length:.0f} m ({stop_count} stops)",
                    "Documented exception: lift/elevator shuttles are shorter than one map segment.",
                    route_index, direction_number,
                    {"points": len(shape), "metres": round(length), "stops": stop_count})
            else:
                add("error", "too_few_shape_points",
                    f"direction has only {len(shape)} shape points over {length:.0f} m ({stop_count} stops)",
                    "Rebuild or import the direction's real shape.",
                    route_index, direction_number,
                    {"points": len(shape), "metres": round(length), "stops": stop_count})

        for segment_index, (start, end) in enumerate(zip(shape, shape[1:])):
            segment = haversine(start, end)
            if representative[3] in approximate:
                if segment > approximate_limit:
                    add("error", "approximate_shape_coarse_segment",
                        f"rebuilt approximate shape has a {segment:.0f} m segment",
                        "Lower max_segment_metres in rebuild_missing_shapes so the approximate line is densified.",
                        route_index, direction_number,
                        {"segment_index": segment_index, "metres": round(segment)})
                continue
            if segment > teleport_limit:
                add("error", "shape_teleport",
                    f"shape jumps {segment:.0f} m between two consecutive points",
                    "Fix the shape geometry; this is too large to be a real city segment.",
                    route_index, direction_number,
                    {"segment_index": segment_index, "metres": round(segment)})
            elif segment > sparse_limit:
                add("warning", "sparse_shape_segment",
                    f"shape has a sparse {segment:.0f} m segment between points",
                    "Documented advisory: the official GTFS shape is sparse; do not invent street geometry.",
                    route_index, direction_number,
                    {"segment_index": segment_index, "metres": round(segment)})

        # Endpoint orientation: the slice must start near the first stop and end
        # near the last stop. If the reverse is much closer, the shape is flipped.
        first_stop = stops[representative[5][0][0]]
        last_stop = stops[representative[5][-1][0]]
        direct = max(
            haversine((first_stop[2], first_stop[3]), shape[0]),
            haversine((last_stop[2], last_stop[3]), shape[-1]),
        )
        reversed_distance = max(
            haversine((first_stop[2], first_stop[3]), shape[-1]),
            haversine((last_stop[2], last_stop[3]), shape[0]),
        )
        if direct > ENDPOINT_LIMIT_METRES and reversed_distance <= ENDPOINT_LIMIT_METRES:
            add("error", "direction_shape_reversed",
                f"shape endpoints fit the reverse order ({direct:.0f} m vs {reversed_distance:.0f} m)",
                "Reverse the shape or the trip's stop snaps so the line is drawn in travel order.",
                route_index, direction_number,
                {"direct_metres": round(direct), "reversed_metres": round(reversed_distance)})
        elif direct > ENDPOINT_LIMIT_METRES:
            add("error", "direction_shape_endpoints_mismatch",
                f"shape endpoints are {direct:.0f} m from the first/last stop",
                "Fix the shape or the stop snaps for this direction.",
                route_index, direction_number, {"metres": round(direct)})

        # Representative stop distance to the displayed shape.
        far_stops = []
        for stop_index in direction["stop_indices"]:
            stop = stops[stop_index]
            distance = distance_to_polyline((stop[2], stop[3]), shape)
            if distance > stop_limit:
                far_stops.append((stop[1], round(distance)))
        if far_stops:
            add("error", "stop_far_from_direction_shape",
                f"{len(far_stops)} representative stops are more than {stop_limit:.0f} m from the displayed shape",
                "Choose the dominant pattern as the direction representative or fix the stop/shape geometry.",
                route_index, direction_number,
                {"stops": far_stops[:10], "worst_metres": max(item[1] for item in far_stops)})

        # Variant branches legitimately use another shape; report them quietly.
        representative_pattern = pattern_key(representative)
        variant_patterns = {
            pattern: count
            for pattern, count in direction["pattern_counts"].items()
            if pattern != representative_pattern
        }
        variant_far = collections.Counter()
        variant_worst = 0.0
        variant_trips = 0
        for pattern, count in variant_patterns.items():
            trip = next(
                trip for trip in direction["candidates"]
                if pattern_key(trip) == pattern
            )
            pattern_far = 0
            for entry in trip[5]:
                stop = stops[entry[0]]
                distance = distance_to_polyline((stop[2], stop[3]), shape)
                if distance > stop_limit:
                    pattern_far += 1
                    variant_worst = max(variant_worst, distance)
            if pattern_far:
                variant_far[trip[5][-1][0]] += pattern_far
                variant_trips += count
        if variant_far:
            add("warning", "variant_stop_off_corridor",
                f"{variant_trips} variant trips have stops more than {stop_limit:.0f} m from the displayed direction shape",
                "Documented advisory: this is a branch/loop variant; the direction's representative pattern is drawn instead.",
                route_index, direction_number,
                {"trips": variant_trips, "worst_metres": round(variant_worst),
                 "stops": [stops[index][1] for index in variant_far]})

        # Representative policy: the displayed pattern should not be a rare branch.
        chosen_count = representative_pattern_count(direction)
        dominant_count = max(direction["pattern_counts"].values())
        if chosen_count < dominant_count:
            policy = override_policies.get(direction["key"])
            if policy in ("full_station_coverage", "longest_pattern"):
                add("info", "direction_representative_full_coverage",
                    f"representative pattern runs {chosen_count} times vs dominant {dominant_count}; chosen for {policy}",
                    "Documented exception: the longer pattern is displayed so required stations stay on the map; active trips still use their own patterns.",
                    route_index, direction_number,
                    {"chosen_runs": chosen_count, "dominant_runs": dominant_count,
                     "chosen_stops": stop_count, "policy": policy})
            else:
                add("error", "direction_rare_variant_representative",
                    f"representative pattern runs {chosen_count} times but the dominant pattern runs {dominant_count} times",
                    "Add this direction to direction_representatives with policy dominant_pattern in Resources/route_overrides.json.",
                    route_index, direction_number,
                    {"chosen_runs": chosen_count, "dominant_runs": dominant_count,
                     "chosen_stops": stop_count})

    # Both directions: identical geometry and identical terminals.
    routes_with_directions = collections.defaultdict(set)
    for route_index, direction_number in directions:
        routes_with_directions[route_index].add(direction_number)
    for route_index, direction_numbers in sorted(routes_with_directions.items()):
        if 0 not in direction_numbers or 1 not in direction_numbers:
            continue
        forward = directions[(route_index, 0)]
        reverse = directions[(route_index, 1)]
        if [tuple(point) for point in forward["shape"]] == [tuple(point) for point in reverse["shape"]]:
            if is_short_shuttle(forward, stops) and is_short_shuttle(reverse, stops):
                add("info", "short_shuttle_shared_shape",
                    "both directions share the same short shuttle geometry",
                    "Documented exception: a two-stop lift/elevator has one physical line.",
                    route_index, 0, {"stops": len(forward["stop_indices"])})
            else:
                add("error", "direction_shapes_identical",
                    "both directions are drawn with exactly the same shape in the same order",
                    "Use the reverse shape for the opposite direction or import the correct geometry.",
                    route_index, 0)
        first_forward = stops[forward["stop_indices"][0]]
        first_reverse = stops[reverse["stop_indices"][0]]
        last_forward = stops[forward["stop_indices"][-1]]
        last_reverse = stops[reverse["stop_indices"][-1]]
        same_start = haversine((first_forward[2], first_forward[3]), (first_reverse[2], first_reverse[3]))
        same_end = haversine((last_forward[2], last_forward[3]), (last_reverse[2], last_reverse[3]))
        if same_start < STOP_SHAPE_LIMIT_METRES and same_end < STOP_SHAPE_LIMIT_METRES:
            if is_short_shuttle(forward, stops) and is_short_shuttle(reverse, stops):
                continue
            add("error", "directions_same_endpoints",
                "both directions start and end at the same pair of stops",
                "Check the direction assignment; one direction's stop order is reversed or collapsed.",
                route_index, 0, {"metres": [round(same_start), round(same_end)]})
        if normalized_name(forward["headsign"]) == normalized_name(reverse["headsign"]):
            if normalized_name(last_forward[1]) != normalized_name(last_reverse[1]):
                add("error", "same_headsign_both_directions",
                    f"both directions show the same headsign {forward['headsign']!r} but end at different stops",
                    "Set a per-trip headsign or use the terminal stop as the direction headsign.",
                    route_index, 0,
                    {"headsign": forward["headsign"],
                     "terminals": [last_forward[1], last_reverse[1]]})

    # Headsigns.
    missing_headsigns = collections.Counter()
    mismatched = collections.defaultdict(set)
    allowed_out_of_bbox = {
        normalized_name(route_key): {normalized_name(value) for value in values}
        for route_key, values in overrides.get("headsign_normalization", {})
        .get("out_of_bbox_headsigns", {}).items()
    }
    for trip in trips:
        route = routes[trip[0]]
        text = headsigns[trip[2]] if 0 <= trip[2] < len(headsigns) else ""
        if is_route_name(text, route):
            missing_headsigns[(trip[0], trip[1])] += 1
            continue
        last_stop = stops[trip[5][-1][0]][1]
        left, right = normalized_name(text), normalized_name(last_stop)
        if left == right or left in right or right in left:
            continue
        mismatched[(trip[0], trip[1], text)].add(last_stop)
    for (route_index, direction), count in sorted(missing_headsigns.items()):
        add("error", "missing_headsign",
            f"{count} trips have an empty or route-name headsign",
            "Use the trip's terminal stop as its headsign; re-run apply_route_overrides.py.",
            route_index, direction, {"trips": count})
    for (route_index, direction, text), last_stops in sorted(mismatched.items()):
        route_key = routes[route_index][0]
        allowed = normalized_name(text) in allowed_out_of_bbox.get(normalized_name(route_key), set())
        if allowed:
            add("info", "out_of_bbox_headsign",
                f"headsign {text!r} names a destination outside the map box (last bundled stop {sorted(last_stops)!r})",
                "Documented exception: the trip continues outside the bundled bounding box; keep the real destination.",
                route_index, direction,
                {"headsign": text, "last_stops": sorted(last_stops)})
        else:
            add("error", "headsign_terminal_mismatch",
                f"headsign {text!r} does not match the trip's last stop {sorted(last_stops)!r}",
                "Fix the headsign in the source feed or add the destination to out_of_bbox_headsigns when it is genuinely outside the box.",
                route_index, direction,
                {"headsign": text, "last_stops": sorted(last_stops)})

    # Representative override integrity.
    override = data.get("direction_representatives", {})
    external = {trip[6]: trip for trip in trips if trip[6]}
    for key, trip_id in sorted(override.items()):
        try:
            route_text, direction_text = key.split("-", 1)
            route_index, direction_number = int(route_text), int(direction_text)
        except ValueError:
            add("error", "direction_representative_override_invalid",
                f"malformed direction key {key!r}", "Use the '<routeIndex>-<direction>' form.")
            continue
        trip = external.get(trip_id)
        if trip is None or trip[0] != route_index or trip[1] != direction_number:
            add("error", "direction_representative_override_invalid",
                f"representative trip {trip_id!r} is not a trip of direction {key}",
                "Point direction_representatives at an existing trip of that route and direction.",
                route_index, direction_number, {"trip_id": trip_id})

    # Approximate shape metadata.
    for shape_index in sorted(approximate):
        if not (0 <= shape_index < len(shapes)):
            add("error", "approximate_shape_invalid",
                f"approximate_shapes references missing shape index {shape_index}",
                "Re-run the fixer so metadata matches the generated shapes.")
    used_shapes = {trip[3] for trip in trips if trip[3] >= 0}
    for shape_index in sorted(approximate - used_shapes):
        add("error", "approximate_shape_unused",
            f"approximate shape {shape_index} is not used by any trip",
            "Remove stale approximate-shape metadata or assign the shape to its trips.")

    # Rail route and station completeness.
    rail_routes = [index for index, route in enumerate(routes) if route[3] in RAIL_LIKE_MODES]
    rail_stops, stations = build_stations(data)
    for route_index in rail_routes:
        direction_numbers = routes_with_directions.get(route_index, set())
        if not direction_numbers:
            add("error", "rail_route_without_trips",
                "rail-like route has no trips", "Fix the import; a rail line without trips cannot be used.",
                route_index)
        elif direction_numbers != {0, 1}:
            add("error", "rail_route_direction_missing",
                f"rail-like route has directions {sorted(direction_numbers)}, expected 0 and 1",
                "Check the direction derivation for this route.", route_index)

    for config_entry in overrides.get("station_completeness", []):
        route_key = config_entry.get("route_key")
        short = config_entry.get("short")
        route_index = None
        for index, route in enumerate(routes):
            if route[0] != route_key:
                continue
            if short is not None and normalized_name(route[1]) != normalized_name(short):
                continue
            route_index = index
            break
        if route_index is None:
            add("error", "station_completeness_route_missing",
                f"configured route {route_key!r} ({short!r}) is missing from the bundle",
                "Update station_completeness in Resources/route_overrides.json or restore the route.")
            continue
        required = [value.strip() for value in config_entry.get("required_stations", [])]
        stop_indices_by_name = collections.defaultdict(list)
        for index, stop in enumerate(stops):
            stop_indices_by_name[normalized_name(stop[1])].append(index)
        station_by_stop = {}
        for station in stations:
            for stop_index in station["stop_indices"]:
                station_by_stop[stop_index] = station
        for name in required:
            normalized = normalized_name(name)
            matches = stop_indices_by_name.get(normalized, [])
            if not matches:
                add("error", "rail_route_missing_station",
                    f"required station {name!r} has no stop in the bundle",
                    "Import the station and its real trips through station_completeness in Resources/route_overrides.json.",
                    route_index, details={"station": name, "missing": "stop"})
                continue
            served_by_route = [
                index for index in matches
                if any(trip[0] == route_index for trip in trips if any(entry[0] == index for entry in trip[5]))
            ]
            if not served_by_route:
                add("error", "rail_route_missing_station",
                    f"required station {name!r} exists but no trip of the route serves it",
                    "Import the route's real trips through station_completeness.",
                    route_index, details={"station": name, "missing": "trip"})
                continue
            missing_directions = []
            for direction_number in (0, 1):
                direction = directions.get((route_index, direction_number))
                if direction is None or not any(
                    normalized_name(stops[stop_index][1]) == normalized
                    for stop_index in direction["stop_indices"]
                ):
                    missing_directions.append(direction_number)
            in_station_layer = any(
                stop_index in station_by_stop
                and any(line_route == route_index for line_route, _ in station_by_stop[stop_index]["lines"])
                for stop_index in served_by_route
            )
            if missing_directions or not in_station_layer:
                details = {"station": name, "missing_directions": missing_directions,
                           "station_layer": in_station_layer}
                add("error", "rail_route_missing_station",
                    f"required station {name!r} is missing from "
                    f"{'directions ' + str(missing_directions) if missing_directions else 'the station layer'}",
                    "Import the real full-length trips so both directions and the station layer contain the station.",
                    route_index, details=details)

    for stop_index in rail_stops:
        if stop_index not in {index for station in stations for index in station["stop_indices"]}:
            add("error", "rail_stop_not_in_station_layer",
                f"rail stop {stops[stop_index][0]} is not grouped into a station",
                "Fix StationLayout grouping input; every rail stop must appear in the station layer.")

    stats = {
        "stops": len(stops),
        "routes": len(routes),
        "rail_routes": len(rail_routes),
        "rail_stops": len(rail_stops),
        "rail_stations": len(stations),
        "directions": len(directions),
        "trips": len(trips),
        "inactive_trips": sum(1 for trip in trips if trip[4] == 0),
        "shapes": len(shapes),
        "approximate_shapes": len(approximate),
        "headsigns": len(headsigns),
        "fallback_directions": sum(1 for direction in directions.values() if direction["fallback_reason"]),
        "short_shuttle_directions": sum(
            1 for direction in directions.values() if is_short_shuttle(direction, stops)
        ),
        "directions_with_rare_representative": sum(
            1 for direction in directions.values()
            if representative_pattern_count(direction) < max(direction["pattern_counts"].values())
        ),
    }
    return findings, stats, directions


def sort_findings(findings):
    severity_order = {"error": 0, "warning": 1, "info": 2}
    return sorted(
        findings,
        key=lambda finding: (
            severity_order.get(finding["severity"], 3),
            finding["code"],
            finding.get("route_index", -1),
            finding.get("direction", -1),
        ),
    )


def print_report(findings, stats, bundle_path):
    print(f"Transit data validation: {bundle_path}")
    print(
        "  stops={stops} routes={routes} rail_routes={rail_routes} "
        "rail_stations={rail_stations} directions={directions} trips={trips} "
        "shapes={shapes} approximate_shapes={approximate_shapes} headsigns={headsigns}".format(**stats)
    )
    print(
        "  fallback_directions={fallback_directions} "
        "short_shuttle_directions={short_shuttle_directions} "
        "inactive_trips={inactive_trips}".format(**stats)
    )
    print()

    for finding in sort_findings(findings):
        context = ""
        if "route_index" in finding:
            context = (
                f"route {finding['route_index']} ({finding['short_name']}, "
                f"{finding['mode']}, {finding['agency']})"
            )
        if "direction" in finding:
            context += f" dir {finding['direction']}"
        print(f"[{finding['severity'].upper()}] {finding['code']} {context}")
        print(f"  issue: {finding['message']}")
        print(f"  fix:   {finding['fix']}")
        details = finding.get("details") or {}
        if details:
            print(f"  data:  {json.dumps(details, ensure_ascii=False, sort_keys=True)}")
        print()

    counts = collections.Counter(finding["severity"] for finding in findings)
    codes = collections.Counter((finding["severity"], finding["code"]) for finding in findings)
    print("Summary")
    print(f"  errors={counts.get('error', 0)} warnings={counts.get('warning', 0)} info={counts.get('info', 0)}")
    for (severity, code), count in sorted(codes.items()):
        print(f"  {severity:<7} {code}: {count}")
    if stats["directions_with_rare_representative"]:
        print(
            "  directions_with_rare_representative="
            f"{stats['directions_with_rare_representative']}"
        )
    print()
    print(
        "RESULT: "
        + ("FAIL" if counts.get("error", 0) else "PASS")
        + f" ({counts.get('error', 0)} errors, {counts.get('warning', 0)} warnings)"
    )


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", default=DEFAULT_BUNDLE)
    parser.add_argument("--overrides", default=DEFAULT_OVERRIDES)
    parser.add_argument("--json", action="store_true", help="emit machine-readable JSON")
    parser.add_argument("--strict", action="store_true", help="fail on warnings too")
    args = parser.parse_args(argv)

    with open(args.bundle, encoding="utf-8") as handle:
        data = json.load(handle)
    overrides = {}
    if args.overrides and os.path.exists(args.overrides):
        with open(args.overrides, encoding="utf-8") as handle:
            overrides = json.load(handle)

    findings, stats, _directions = validate_bundle(data, overrides)
    counts = collections.Counter(finding["severity"] for finding in findings)

    if args.json:
        print(json.dumps({
            "bundle": args.bundle,
            "stats": stats,
            "findings": sort_findings(findings),
            "summary": {
                "errors": counts.get("error", 0),
                "warnings": counts.get("warning", 0),
                "info": counts.get("info", 0),
            },
        }, ensure_ascii=False, indent=2))
    else:
        print_report(findings, stats, args.bundle)

    if counts.get("error", 0):
        return 1
    if args.strict and counts.get("warning", 0):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
