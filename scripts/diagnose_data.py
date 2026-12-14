#!/usr/bin/env python3
"""Diagnose HowToGo transit data: stop coverage, route geometry, and sources.

Reads the raw GTFS feeds in GTFS/ and the bundled
Resources/napoli_transit.json, then reports:

  * every known station (Cumana, Circumflegrea, Line 2, metro, funicular)
    against the raw feeds and against the bundle, including the nearest
    bundled stop within 150 m;
  * served stops that the bundle silently drops, with the reason;
  * route geometry health: missing shapes, straight-line fallbacks,
    non-monotonic stop -> shape indices and stop-to-shape distance;
  * a focused report for ANM route 151 (the reported geometry bug);
  * which source actually contains Naples Metro Line 2;
  * optionally, a live BusOne join check (--live) for trip_id/shape mismatch.

This script never writes app data. It is diagnostic only, so the findings can
be checked before scripts/build_transit_data.py is changed.

Usage:
    python3 scripts/diagnose_data.py [--live] [--json PATH]
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import os
import sys
import urllib.request
from collections import Counter, defaultdict
from dataclasses import dataclass, field

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FEED_ROOT = os.path.join(ROOT, "GTFS")
BUNDLE_PATH = os.path.join(ROOT, "Resources", "napoli_transit.json")

# Same padded comune di Napoli box used by build_transit_data.py.
BBOX = (40.78, 14.13, 40.92, 14.42)

# A stop is considered "at" a known station when it is this close.
NEAR_METRES = 150
# Beyond this the builder refuses to attach a shape point (see the script).
SHAPE_SNAP_METRES = 500

LIVE_VEHICLES_URL = "https://proxy.busone.app/anm/gtfs-rt/vehicle-positions.json"


@dataclass(frozen=True)
class KnownStation:
    key: str
    name: str
    lat: float
    lon: float
    lines: tuple[str, ...]


# Coordinates are the published station locations used by the round-2
# acceptance cases and by OSM/operator data. They are expectations, not feed
# input: the diagnostic reports the distance instead of snapping to them.
KNOWN_STATIONS = [
    # Cumana (EAV) — the reported Fuorigrotta..Gerolomini gap.
    KnownStation("cumana-montesanto", "Montesanto", 40.84705, 14.24533, ("Cumana",)),
    KnownStation("cumana-corso-ve", "Corso Vittorio Emanuele", 40.83655, 14.22106, ("Cumana",)),
    KnownStation("cumana-fuorigrotta", "Fuorigrotta", 40.82801, 14.20164, ("Cumana",)),
    KnownStation("cumana-mostra", "Mostra", 40.82469, 14.19321, ("Cumana",)),
    KnownStation("cumana-edenlandia", "Edenlandia", 40.82034, 14.18354, ("Cumana",)),
    KnownStation("cumana-agnano", "Agnano", 40.81782, 14.17654, ("Cumana",)),
    KnownStation("cumana-bagnoli", "Bagnoli", 40.81518, 14.16682, ("Cumana",)),
    KnownStation("cumana-dazio", "Dazio", 40.81729, 14.16000, ("Cumana",)),
    KnownStation("cumana-gerolomini", "Gerolomini", 40.82065, 14.13530, ("Cumana",)),
    KnownStation("cumana-pozzuoli", "Pozzuoli", 40.82478, 14.12143, ("Cumana",)),
    KnownStation("cumana-lucrino", "Lucrino", 40.82924, 14.08351, ("Cumana",)),
    KnownStation("cumana-arco-felice", "Arco Felice", 40.83289, 14.10147, ("Cumana",)),
    KnownStation("cumana-torregaveta", "Torregaveta", 40.81164, 14.04526, ("Cumana",)),
    # Circumflegrea (EAV).
    KnownStation("circum-soccavo", "Soccavo", 40.84391, 14.20091, ("Circumflegrea",)),
    KnownStation("circum-traiano", "Rione Traiano", 40.84514, 14.19411, ("Circumflegrea",)),
    KnownStation("circum-pianura", "Pianura", 40.85601, 14.16281, ("Circumflegrea",)),
    KnownStation("circum-la-trencia", "La Trencia", 40.85417, 14.17165, ("Circumflegrea",)),
    KnownStation("circum-pisani", "Pisani", 40.86523, 14.14352, ("Circumflegrea",)),
    KnownStation("circum-quarto-centro", "Quarto Centro", 40.88005, 14.14519, ("Circumflegrea",)),
    KnownStation("circum-quarto", "Quarto", 40.88024, 14.13624, ("Circumflegrea",)),
    # Line 2 (Trenitalia) — acceptance case Campi Flegrei -> Centro Storico.
    KnownStation("l2-pozzuoli-solfatara", "Pozzuoli Solfatara", 40.82696, 14.12618, ("Line 2",)),
    KnownStation("l2-bagnoli", "Bagnoli", 40.81518, 14.16682, ("Line 2",)),
    KnownStation("l2-cavalleggeri", "Cavalleggeri d'Aosta", 40.81864, 14.18569, ("Line 2",)),
    KnownStation("l2-campi-flegrei", "Napoli Campi Flegrei", 40.82179, 14.19466, ("Line 2",)),
    KnownStation("l2-mergellina", "Napoli Mergellina", 40.83086, 14.21866, ("Line 2",)),
    KnownStation("l2-piazza-amedeo", "Piazza Amedeo", 40.83782, 14.23298, ("Line 2",)),
    KnownStation("l2-montesanto", "Napoli Montesanto", 40.84712, 14.24403, ("Line 2",)),
    KnownStation("l2-piazza-cavour", "Piazza Cavour", 40.85455, 14.25519, ("Line 2",)),
    KnownStation("l2-garibaldi", "Napoli Piazza Garibaldi", 40.85249, 14.27219, ("Line 2",)),
    KnownStation("l2-gianturco", "Napoli Gianturco", 40.85325, 14.28822, ("Line 2",)),
    # Metro Line 1 / Line 6 (ANM).
    KnownStation("m1-garibaldi", "Garibaldi", 40.85266, 14.26905, ("Metro 1",)),
    KnownStation("m1-duomo", "Duomo", 40.84839, 14.26158, ("Metro 1",)),
    KnownStation("m1-universita", "Università", 40.84347, 14.25605, ("Metro 1",)),
    KnownStation("m1-toledo", "Toledo", 40.84223, 14.24879, ("Metro 1",)),
    KnownStation("m1-dante", "Dante", 40.84734, 14.24899, ("Metro 1",)),
    KnownStation("m1-municipio", "Municipio", 40.84024, 14.25292, ("Metro 1",)),
    KnownStation("m1-vanvitelli", "Vanvitelli", 40.84439, 14.23602, ("Metro 1",)),
    KnownStation("m1-medaglie-doro", "Medaglie d'Oro", 40.84937, 14.23180, ("Metro 1",)),
    KnownStation("m1-piscinola", "Piscinola", 40.89293, 14.23984, ("Metro 1",)),
]


# ---------------------------------------------------------------------------
# GTFS loading


def read_csv(path: str):
    with open(path, encoding="utf-8-sig", newline="") as handle:
        yield from csv.DictReader(handle)


def parse_time(value: str | None) -> int | None:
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


def parse_float(value: str | None) -> float | None:
    try:
        return float(value)  # type: ignore[arg-type]
    except (TypeError, ValueError):
        return None


def in_box(lat: float, lon: float) -> bool:
    return BBOX[0] <= lat <= BBOX[2] and BBOX[1] <= lon <= BBOX[3]


def service_mask(feed: RawFeed, service_id: str, dates: dict[int, str]) -> int:
    """Bits for the profile dates on which this service runs."""
    mask = 0
    days = feed.service_days.get(service_id, {})
    weekday_keys = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    import datetime as _datetime

    for calendar in feed.calendars:
        if calendar.get("service_id") != service_id:
            continue
        start = (calendar.get("start_date") or "").strip()
        end = (calendar.get("end_date") or "").strip()
        for bit, date in dates.items():
            if not (start <= date <= end):
                continue
            weekday = weekday_keys[_datetime.datetime.strptime(date, "%Y%m%d").weekday()]
            if (calendar.get(weekday) or "0").strip() == "1":
                mask |= bit

    for bit, date in dates.items():
        exception = days.get(date)
        if exception == 1:
            mask |= bit
        elif exception == 2:
            mask &= ~bit
    return mask


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    radius = 6_371_000.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = phi2 - phi1
    dlambda = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2
    return 2 * radius * math.asin(math.sqrt(a))


@dataclass
class RawStop:
    feed: str
    stop_id: str
    name: str
    lat: float
    lon: float
    location_type: str
    parent: str = ""


@dataclass
class RawTrip:
    feed: str
    trip_id: str
    route_id: str
    service_id: str
    direction: str
    headsign: str
    shape_id: str
    stops: list[tuple[int, str, int]] = field(default_factory=list)


@dataclass
class RawFeed:
    name: str
    directory: str
    stops: dict[str, RawStop] = field(default_factory=dict)
    routes: dict[str, dict] = field(default_factory=dict)
    trips: dict[str, RawTrip] = field(default_factory=dict)
    shapes: dict[str, list[tuple[float, float]]] = field(default_factory=dict)
    service_days: dict[str, dict[str, int]] = field(default_factory=dict)
    calendars: list[dict] = field(default_factory=list)
    calendar_end: str | None = None
    agency_names: list[str] = field(default_factory=list)


def load_feed(name: str, directory: str) -> RawFeed | None:
    if not os.path.isdir(directory):
        return None
    feed = RawFeed(name=name, directory=directory)

    for row in read_csv(os.path.join(directory, "stops.txt")):
        lat, lon = parse_float(row.get("stop_lat")), parse_float(row.get("stop_lon"))
        if lat is None or lon is None:
            continue
        feed.stops[row["stop_id"]] = RawStop(
            feed=name,
            stop_id=row["stop_id"],
            name=(row.get("stop_name") or "").strip(),
            lat=lat,
            lon=lon,
            location_type=(row.get("location_type") or "").strip(),
            parent=(row.get("parent_station") or "").strip(),
        )

    for row in read_csv(os.path.join(directory, "routes.txt")):
        feed.routes[row["route_id"]] = row

    for row in read_csv(os.path.join(directory, "trips.txt")):
        feed.trips[row["trip_id"]] = RawTrip(
            feed=name,
            trip_id=row["trip_id"],
            route_id=row["route_id"],
            service_id=row.get("service_id") or "",
            direction=(row.get("direction_id") or "").strip(),
            headsign=(row.get("trip_headsign") or "").strip(),
            shape_id=(row.get("shape_id") or "").strip(),
        )

    for row in read_csv(os.path.join(directory, "stop_times.txt")):
        trip = feed.trips.get(row["trip_id"])
        if trip is None:
            continue
        arrival = parse_time(row.get("arrival_time")) or parse_time(row.get("departure_time"))
        if arrival is None:
            continue
        try:
            sequence = int(row["stop_sequence"])
        except (TypeError, ValueError):
            continue
        trip.stops.append((sequence, row["stop_id"], arrival))

    shape_path = os.path.join(directory, "shapes.txt")
    if os.path.exists(shape_path):
        raw_shapes: dict[str, list[tuple[int, float, float]]] = defaultdict(list)
        for row in read_csv(shape_path):
            lat, lon = parse_float(row.get("shape_pt_lat")), parse_float(row.get("shape_pt_lon"))
            if lat is None or lon is None:
                continue
            raw_shapes[row["shape_id"]].append((int(row["shape_pt_sequence"]), lat, lon))
        for shape_id, points in raw_shapes.items():
            points.sort()
            feed.shapes[shape_id] = [(lat, lon) for _, lat, lon in points]

    # Service dates: enough to explain why a trip was dropped.
    calendar_dates = os.path.join(directory, "calendar_dates.txt")
    if os.path.exists(calendar_dates):
        for row in read_csv(calendar_dates):
            date = (row.get("date") or "").strip()
            if not date:
                continue
            try:
                exception = int((row.get("exception_type") or "0").strip())
            except ValueError:
                continue
            feed.service_days.setdefault(row["service_id"], {})[date] = exception
            if feed.calendar_end is None or date > feed.calendar_end:
                feed.calendar_end = date
    calendar = os.path.join(directory, "calendar.txt")
    if os.path.exists(calendar):
        for row in read_csv(calendar):
            feed.calendars.append(row)
            end = (row.get("end_date") or "").strip()
            if end and (feed.calendar_end is None or end > feed.calendar_end):
                feed.calendar_end = end

    agency_path = os.path.join(directory, "agency.txt")
    if os.path.exists(agency_path):
        feed.agency_names = [(r.get("agency_name") or "").strip() for r in read_csv(agency_path)]

    return feed


def load_bundle(path: str) -> dict:
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


# ---------------------------------------------------------------------------
# Bundle helpers


class Bundle:
    def __init__(self, payload: dict):
        self.payload = payload
        self.stops = payload["stops"]
        self.routes = payload["routes"]
        self.trips = payload["trips"]
        self.shapes = payload["shapes"]
        self.stop_index = {row[0]: index for index, row in enumerate(self.stops)}
        self.route_index = {row[0]: index for index, row in enumerate(self.routes)}

    def stop(self, index: int):
        return self.stops[index] if 0 <= index < len(self.stops) else None

    def routes_at_stop(self, stop_index: int) -> list[list]:
        found = {}
        for trip in self.trips:
            if any(entry[0] == stop_index for entry in trip[5]):
                found[trip[0]] = self.routes[trip[0]]
        return list(found.values())

    def nearest_stop(self, lat: float, lon: float) -> tuple[float, list] | None:
        best = None
        for row in self.stops:
            distance = haversine_m(lat, lon, row[2], row[3])
            if best is None or distance < best[0]:
                best = (distance, row)
        return best


# ---------------------------------------------------------------------------
# Checks


def stop_coverage(feeds: list[RawFeed], bundle: Bundle, profile_dates: dict[int, str]) -> dict:
    report = {"known": [], "missing_served": [], "summary": {}}

    for station in KNOWN_STATIONS:
        entry = {
            "key": station.key,
            "name": station.name,
            "lines": list(station.lines),
            "expected": [station.lat, station.lon],
            "raw": [],
            "bundle": None,
            "nearest": None,
        }
        for feed in feeds:
            for stop in feed.stops.values():
                distance = haversine_m(station.lat, station.lon, stop.lat, stop.lon)
                if distance <= NEAR_METRES:
                    entry["raw"].append({
                        "feed": feed.name,
                        "stop_id": stop.stop_id,
                        "name": stop.name,
                        "distance_m": round(distance, 1),
                        "location_type": stop.location_type,
                    })
        bundle_index = None
        for index, row in enumerate(bundle.stops):
            distance = haversine_m(station.lat, station.lon, row[2], row[3])
            if distance <= 5:
                bundle_index = index
                entry["bundle"] = {"id": row[0], "name": row[1], "distance_m": round(distance, 1)}
                break
        nearest = bundle.nearest_stop(station.lat, station.lon)
        if nearest:
            distance, row = nearest
            routes = bundle.routes_at_stop(bundle.stop_index[row[0]])
            entry["nearest"] = {
                "id": row[0],
                "name": row[1],
                "distance_m": round(distance, 1),
                "within_150m": distance <= NEAR_METRES,
                "routes": sorted({r[1] for r in routes}),
            }
        report["known"].append(entry)

    # Served stops inside the box that never reach the bundle.
    for feed in feeds:
        trips_by_stop: dict[str, list[RawTrip]] = defaultdict(list)
        for trip in feed.trips.values():
            seen = {sid for _, sid, _ in trip.stops}
            for stop_id in seen:
                trips_by_stop[stop_id].append(trip)
        for stop_id, serving in trips_by_stop.items():
            stop = feed.stops.get(stop_id)
            if stop is None or not in_box(stop.lat, stop.lon):
                continue
            if f"{feed.name}:{stop_id}" in bundle.stop_index:
                continue
            routes = sorted({feed.routes[t.route_id].get("route_short_name", "")
                             for t in serving if t.route_id in feed.routes})
            masks = [service_mask(feed, trip.service_id, profile_dates) for trip in serving]
            # A trip survives clipping when at least two of its stops are in
            # the box.  Re-evaluate that here so the reason is exact.
            survives_clip = 0
            for trip in serving:
                inside = [sid for _, sid, _ in trip.stops
                          if sid in feed.stops and in_box(feed.stops[sid].lat, feed.stops[sid].lon)]
                if len(inside) >= 2:
                    survives_clip += 1
            if survives_clip == 0:
                reason = "clipped_out"
            elif all(mask == 0 for mask in masks):
                reason = "no_service_on_profile_dates"
            else:
                reason = "not_retained"
            report["missing_served"].append({
                "feed": feed.name,
                "stop_id": stop_id,
                "name": stop.name,
                "lat": round(stop.lat, 5),
                "lon": round(stop.lon, 5),
                "routes": routes[:8],
                "reason": reason,
            })

    report["summary"] = {
        "known_stations": len(KNOWN_STATIONS),
        "known_with_raw": sum(1 for e in report["known"] if e["raw"]),
        "known_in_bundle": sum(1 for e in report["known"] if e["bundle"]),
        "known_nearest_within_150m": sum(1 for e in report["known"]
                                         if e["nearest"] and e["nearest"]["within_150m"]),
        "missing_served_stops": len(report["missing_served"]),
        "missing_by_reason": dict(Counter(item["reason"] for item in report["missing_served"])),
    }
    return report


def shape_distance_m(stop_lat: float, stop_lon: float,
                     points: list[tuple[float, float]]) -> tuple[float, int]:
    best_distance = float("inf")
    best_index = -1
    cos_lat = math.cos(math.radians(stop_lat))
    for index, (lat, lon) in enumerate(points):
        dlat = (lat - stop_lat) * 111_320
        dlon = (lon - stop_lon) * 111_320 * cos_lat
        distance = math.hypot(dlat, dlon)
        if distance < best_distance:
            best_distance = distance
            best_index = index
    return best_distance, best_index


def monotonic_assignment(stop_coords: list[tuple[float, float]],
                         points: list[tuple[float, float]]) -> list[int]:
    """Greedy forward search: the smallest index advance per stop."""
    result = []
    cursor = 0
    for lat, lon in stop_coords:
        best_distance = float("inf")
        best_index = cursor
        for index in range(cursor, len(points)):
            distance = haversine_m(lat, lon, points[index][0], points[index][1])
            if distance < best_distance:
                best_distance = distance
                best_index = index
        result.append(best_index)
        cursor = best_index
    return result


def geometry_audit(feeds: list[RawFeed], bundle: Bundle, focus_route: str = "151") -> dict:
    report = {
        "bundle": {
            "routes": len(bundle.routes),
            "shapes": len(bundle.shapes),
            "trips": len(bundle.trips),
            "routes_without_shape": [],
            "trips_backward_indices": 0,
            "segments_backward_indices": 0,
            "stop_entries_missing_shape": 0,
            "stop_entries_total": 0,
            "worst_routes": [],
        },
        "focus": None,
        "raw_eav_cumana": {},
    }

    route_bad = Counter()
    route_total = Counter()
    for trip in bundle.trips:
        route = bundle.routes[trip[0]]
        key = (route[0], route[1].strip(), route[3], trip[1])
        indices = [entry[2] for entry in trip[5]]
        route_total[key] += 1
        if trip[3] >= 0:
            for index in indices:
                report["bundle"]["stop_entries_total"] += 1
                if index < 0:
                    report["bundle"]["stop_entries_missing_shape"] += 1
        # A -1 means "no shape point within 500 m"; comparing it with a real
        # index would report every missing snap as a backward segment.
        monotonic = [index for index in indices if index >= 0]
        backward = sum(
            1 for i in range(len(monotonic) - 1) if monotonic[i] > monotonic[i + 1]
        )
        if backward:
            route_bad[key] += 1
            report["bundle"]["trips_backward_indices"] += 1
            report["bundle"]["segments_backward_indices"] += backward

    shaped_routes = set()
    for trip in bundle.trips:
        if trip[3] >= 0:
            shaped_routes.add(trip[0])
    for route_index, route in enumerate(bundle.routes):
        if route_index not in shaped_routes:
            report["bundle"]["routes_without_shape"].append({
                "id": route[0], "short": route[1], "mode": route[3],
            })

    for key, count in route_bad.most_common(15):
        report["bundle"]["worst_routes"].append({
            "route": key[0], "short": key[1], "mode": key[2], "direction": key[3],
            "bad_trips": count, "trips": route_total[key],
        })

    # Focused route audit (raw + bundle + monotonic alternative).
    for feed in feeds:
        matches = [rid for rid, row in feed.routes.items()
                   if (row.get("route_short_name") or "").strip() == focus_route]
        if not matches:
            continue
        route_id = matches[0]
        route_trips = [trip for trip in feed.trips.values() if trip.route_id == route_id]
        focus = {
            "feed": feed.name,
            "route_id": route_id,
            "trips": len(route_trips),
            "directions": dict(Counter(t.direction or "(empty)" for t in route_trips)),
            "shapes": [shape for shape, _ in Counter(t.shape_id for t in route_trips).most_common(4)],
            "directions_detail": [],
        }
        for direction in sorted({t.direction for t in route_trips}):
            sample = next(t for t in route_trips if t.direction == direction and t.shape_id in feed.shapes)
            points = feed.shapes[sample.shape_id]
            ordered = sorted(sample.stops)
            coordinates = [(feed.stops[sid].lat, feed.stops[sid].lon)
                           for _, sid, _ in ordered if sid in feed.stops]
            nearest = [shape_distance_m(lat, lon, points) for lat, lon in coordinates]
            monotonic = monotonic_assignment(coordinates, points)
            backwards = sum(1 for i in range(len(nearest) - 1)
                            if nearest[i][1] > nearest[i + 1][1])
            focus["directions_detail"].append({
                "direction": direction or "(empty)",
                "headsign": sample.headsign,
                "shape_id": sample.shape_id,
                "shape_points": len(points),
                "stops": len(coordinates),
                "nearest_max_distance_m": round(max(d for d, _ in nearest), 1),
                "nearest_backward_segments": backwards,
                "nearest_indices": [index for _, index in nearest],
                "monotonic_indices": monotonic,
                "monotonic_max_distance_m": round(max(
                    haversine_m(coordinates[i][0], coordinates[i][1],
                                points[monotonic[i]][0], points[monotonic[i]][1])
                    for i in range(len(coordinates))
                ), 1),
                "shape_endpoints_near_termini_m": [
                    round(min(haversine_m(coordinates[0][0], coordinates[0][1], p[0], p[1])
                              for p in points[:10]), 1),
                    round(min(haversine_m(coordinates[-1][0], coordinates[-1][1], p[0], p[1])
                              for p in points[-10:]), 1),
                ],
            })
        # The bundle's representative for this route.
        bundle_route = next((row for row in bundle.routes if row[1].strip() == focus_route), None)
        if bundle_route:
            bundle_trips = [t for t in bundle.trips if t[0] == bundle.route_index[bundle_route[0]]]
            focus["bundle"] = {
                "trips": len(bundle_trips),
                "directions": dict(Counter(t[1] for t in bundle_trips)),
                "shapes": sorted({t[3] for t in bundle_trips}),
            }
        report["focus"] = focus
        break

    # EAV Cumana the way the bundle sees it (the reported missing stops).
    for feed in feeds:
        if feed.name != "EAV":
            continue
        cumana_routes = [rid for rid, row in feed.routes.items()
                         if (row.get("route_type") or "") in ("2",)
                         and any(token in (row.get("route_long_name") or "").upper()
                                 for token in ("BAGNOLI", "TORREGAVETA", "MONTESANTO"))]
        detail = {}
        for route_id in cumana_routes:
            trips = [t for t in feed.trips.values() if t.route_id == route_id]
            in_box_trips = []
            for trip in trips:
                inside = [(seq, sid) for seq, sid, _ in trip.stops
                          if sid in feed.stops and in_box(feed.stops[sid].lat, feed.stops[sid].lon)]
                if len(inside) >= 2:
                    in_box_trips.append((trip, inside))
            detail[route_id] = {
                "trips": len(trips),
                "direction_ids": dict(Counter(t.direction or "(empty)" for t in trips)),
                "trips_with_2plus_in_box_stops": len(in_box_trips),
                "example_stops": [
                    feed.stops[sid].name for _, sid in sorted(in_box_trips[0][1])
                ] if in_box_trips else [],
                "shapes_in_feed": sorted({t.shape_id for t in trips if t.shape_id in feed.shapes}),
            }
        report["raw_eav_cumana"] = detail

    return report


def feed_gap_audit(feeds: list[RawFeed], profile_dates: dict[int, str]) -> list[dict]:
    """Per-feed field gaps that the bundle cannot repair honestly."""
    rows = []
    for feed in feeds:
        blank_direction = sum(1 for trip in feed.trips.values() if not trip.direction)
        blank_shape = sum(1 for trip in feed.trips.values() if not trip.shape_id)
        active_services = {
            trip.service_id for trip in feed.trips.values()
            if service_mask(feed, trip.service_id, profile_dates)
        }
        all_services = {trip.service_id for trip in feed.trips.values()}
        rows.append({
            "feed": feed.name,
            "trips": len(feed.trips),
            "blank_direction": blank_direction,
            "blank_shape": blank_shape,
            "services_active_on_profile_dates": len(active_services),
            "services_total": len(all_services),
            "calendar_end": feed.calendar_end,
            "agencies": feed.agency_names,
            "stale_bus_schedule": feed.name == "EAV" and len(active_services) < 40,
        })
    return rows


def line2_source_audit(feeds: list[RawFeed]) -> dict:
    report = {"sources": [], "feeds_with_line2": []}
    for feed in feeds:
        # Only rail/metro routes count: EAV has a bus route literally called
        # "CSM Linea 2", which is not Naples Metro Line 2.
        hits = [row for row in feed.routes.values()
                if (row.get("route_type") or "") in ("1", "2")
                and ("METROPOLIT" in (row.get("route_long_name") or "").upper()
                     or "LINEA 2" in (row.get("route_long_name") or "").upper()
                     or (row.get("route_short_name") or "").upper() in ("MET", "M2"))]
        stations = []
        for station in KNOWN_STATIONS:
            if "Line 2" not in station.lines:
                continue
            for stop in feed.stops.values():
                distance = haversine_m(station.lat, station.lon, stop.lat, stop.lon)
                if distance <= NEAR_METRES:
                    stations.append({
                        "station": station.name,
                        "feed_stop": stop.stop_id,
                        "feed_name": stop.name,
                        "distance_m": round(distance, 1),
                    })
        entry = {
            "feed": feed.name,
            "directory": os.path.relpath(feed.directory, ROOT),
            "routes": [{"id": r.get("route_id"), "short": r.get("route_short_name"),
                        "long": r.get("route_long_name"), "type": r.get("route_type")}
                       for r in hits],
            "line2_station_matches": stations,
            "calendar_end": feed.calendar_end,
            "agencies": feed.agency_names,
        }
        report["sources"].append(entry)
        if hits and len(stations) >= 5:
            report["feeds_with_line2"].append(feed.name)

    feed_info = os.path.join(FEED_ROOT, "trenitalia", "feed_info.txt")
    if os.path.exists(feed_info):
        rows = list(read_csv(feed_info))
        report["trenitalia_feed_info"] = rows[0] if rows else {}
    attribution = os.path.join(FEED_ROOT, "trenitalia", "attributions.txt")
    if os.path.exists(attribution):
        report["trenitalia_attribution"] = list(read_csv(attribution))
    license_path = os.path.join(FEED_ROOT, "trenitalia", "LICENSE")
    if not os.path.exists(license_path):
        report["trenitalia_license_note"] = (
            "Feed is published as CC BY 4.0 by deryclem/trenitalia-gtfs; "
            "attribute Trenitalia / NAP in README and in-app data credits."
        )
    return report


def live_join_audit(bundle: Bundle, timeout: int = 20) -> dict:
    report = {"url": LIVE_VEHICLES_URL, "ok": False}
    try:
        request = urllib.request.Request(LIVE_VEHICLES_URL, headers={
            "User-Agent": "HowToGo diagnostic",
            "X-BusOne-Client": "howtogo",
            "X-BusOne-Use": "personal",
        })
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = json.load(response)
    except Exception as error:  # network is optional in this diagnostic
        report["error"] = repr(error)
        return report

    vehicles = payload.get("entity") or payload.get("data") or []
    matched = 0
    unmatched = []
    for entity in vehicles:
        vehicle = entity.get("vehicle") or entity
        trip_id = (vehicle.get("trip") or {}).get("trip_id") or vehicle.get("trip_id")
        if not trip_id:
            continue
        trip = bundle.trips_by_external_id.get(trip_id) if hasattr(bundle, "trips_by_external_id") else None
        if trip is None:
            trip = next((t for t in bundle.trips if len(t) > 6 and t[6] == trip_id), None)
        if trip is None:
            unmatched.append(trip_id)
        else:
            matched += 1
    report["ok"] = True
    report["vehicles"] = len(vehicles)
    report["trip_id_matched"] = matched
    report["trip_id_unmatched"] = len(unmatched)
    report["unmatched_sample"] = unmatched[:10]
    return report


# ---------------------------------------------------------------------------
# Output


def print_known(report: dict) -> None:
    print("\n== Known stations ==")
    for entry in report["known"]:
        nearest = entry["nearest"]
        line = f"{entry['name']:28s} [{', '.join(entry['lines'])}]"
        if entry["bundle"]:
            line += f" bundle={entry['bundle']['id']}"
        elif nearest and nearest["within_150m"]:
            line += f" bundle≈{nearest['id']} ({nearest['distance_m']} m)"
        else:
            line += " MISSING"
            if nearest:
                line += f" (nearest {nearest['name']} {nearest['distance_m']} m)"
        if entry["raw"]:
            line += " raw=" + ",".join(f"{r['feed']}:{r['stop_id']}" for r in entry["raw"][:3])
        print(line)


def print_coverage(report: dict) -> None:
    summary = report["summary"]
    print("\n== Stop coverage ==")
    print(f"known stations: {summary['known_stations']}, "
          f"present raw: {summary['known_with_raw']}, "
          f"exact in bundle: {summary['known_in_bundle']}, "
          f"nearest<=150m: {summary['known_nearest_within_150m']}")
    print(f"served in-box stops missing from bundle: {summary['missing_served_stops']}")
    by_feed = Counter(item["feed"] for item in report["missing_served"])
    print("  " + ", ".join(f"{feed}: {count}" for feed, count in by_feed.items()))
    for reason, count in summary.get("missing_by_reason", {}).items():
        print(f"  reason {reason}: {count}")


def print_geometry(report: dict) -> None:
    bundle = report["bundle"]
    print("\n== Geometry audit ==")
    print(f"routes: {bundle['routes']}, shapes: {bundle['shapes']}, trips: {bundle['trips']}")
    print(f"routes without any shape: {len(bundle['routes_without_shape'])}")
    for route in bundle["routes_without_shape"]:
        print(f"  {route['id']} {route['short']} ({route['mode']})")
    print(f"trips with backward stop->shape indices: {bundle['trips_backward_indices']}")
    print(f"backward segments: {bundle['segments_backward_indices']}")
    print(f"stop entries missing a shape index: {bundle['stop_entries_missing_shape']}"
          f"/{bundle['stop_entries_total']}")
    for worst in bundle["worst_routes"]:
        print(f"  {worst['short']:5s} dir {worst['direction']}: "
              f"{worst['bad_trips']}/{worst['trips']} trips backward")

    if report["focus"]:
        focus = report["focus"]
        print(f"\n-- Focus route {focus['route_id']} in {focus['feed']} --")
        for detail in focus["directions_detail"]:
            print(f"  dir {detail['direction']} {detail['headsign'] or ''}: "
                  f"{detail['stops']} stops, {detail['shape_points']} points, "
                  f"backward {detail['nearest_backward_segments']}, "
                  f"max snap {detail['nearest_max_distance_m']} m, "
                  f"monotonic max {detail['monotonic_max_distance_m']} m")
        if focus.get("bundle"):
            print(f"  bundle: {focus['bundle']['trips']} trips, "
                  f"directions {focus['bundle']['directions']}, "
                  f"shapes {focus['bundle']['shapes']}")

    if report["raw_eav_cumana"]:
        print("\n-- EAV Cumana routes as seen by the builder --")
        for route_id, detail in report["raw_eav_cumana"].items():
            print(f"  {route_id}: trips {detail['trips']}, "
                  f"directions {detail['direction_ids']}, "
                  f"trips with >=2 in-box stops {detail['trips_with_2plus_in_box_stops']}")
            if detail["example_stops"]:
                print(f"    e.g. {' -> '.join(detail['example_stops'])}")


def print_line2(report: dict) -> None:
    print("\n== Line 2 source audit ==")
    for source in report["sources"]:
        print(f"{source['feed']}: routes={source['routes']}, "
              f"station matches={len(source['line2_station_matches'])}, "
              f"calendar end={source['calendar_end']}")
        for match in source["line2_station_matches"][:6]:
            print(f"  {match['station']}: {match['feed_name']} ({match['distance_m']} m)")
    if report.get("feeds_with_line2"):
        print("Line 2 found in: " + ", ".join(report["feeds_with_line2"]))
    else:
        print("Line 2 not found in any local feed.")


def render_markdown(report: dict) -> str:
    lines = ["# Step 1 data diagnosis (generated)", ""]
    cov = report["coverage"]
    lines += [
        "## Coverage",
        "",
        f"- Known stations: {cov['summary']['known_stations']}",
        f"- Present in raw feeds: {cov['summary']['known_with_raw']}",
        f"- Exact stop in bundle: {cov['summary']['known_in_bundle']}",
        f"- Nearest bundled stop within {NEAR_METRES} m: {cov['summary']['known_nearest_within_150m']}",
        f"- Served in-box stops missing from bundle: {cov['summary']['missing_served_stops']}",
        "",
        "| Station | Lines | Bundle | Nearest | Distance |",
        "|---|---|---|---|---|",
    ]
    for entry in cov["known"]:
        nearest = entry["nearest"]
        lines.append("| {name} | {lines} | {bundle} | {near} | {distance} |".format(
            name=entry["name"],
            lines=", ".join(entry["lines"]),
            bundle=entry["bundle"]["id"] if entry["bundle"] else "—",
            near=nearest["name"] if nearest else "—",
            distance=f"{nearest['distance_m']} m" if nearest else "—",
        ))
    geom = report["geometry"]
    lines += [
        "",
        "## Geometry",
        "",
        f"- Routes without any shape: {len(geom['bundle']['routes_without_shape'])}",
        f"- Trips with backward stop→shape indices: {geom['bundle']['trips_backward_indices']}",
        f"- Backward segments: {geom['bundle']['segments_backward_indices']}",
        f"- Stop entries missing a shape index: "
        f"{geom['bundle']['stop_entries_missing_shape']}/{geom['bundle']['stop_entries_total']}",
        "",
    ]
    if geom.get("focus"):
        lines += [f"### Focus route {geom['focus']['route_id']}", ""]
        for detail in geom["focus"]["directions_detail"]:
            lines.append(
                f"- direction {detail['direction']}: {detail['stops']} stops, "
                f"{detail['shape_points']} shape points, "
                f"{detail['nearest_backward_segments']} backward segments, "
                f"max snap {detail['nearest_max_distance_m']} m"
            )
    lines += ["", "## Line 2", ""]
    for source in report["line2"]["sources"]:
        lines.append(f"- {source['feed']}: {len(source['line2_station_matches'])} station matches, "
                     f"routes {[r['short'] for r in source['routes']]}")
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--live", action="store_true", help="also probe BusOne live feeds")
    parser.add_argument("--json", help="write the full report as JSON")
    parser.add_argument("--markdown", help="write a compact markdown report")
    args = parser.parse_args()

    feeds = []
    for name, directory in (("ANM", "anm"), ("EAV", "eav"), ("TRENITALIA", "trenitalia")):
        feed = load_feed(name, os.path.join(FEED_ROOT, directory))
        if feed is None:
            print(f"! skipped missing feed {name} ({directory})", file=sys.stderr)
            continue
        feeds.append(feed)

    if not os.path.exists(BUNDLE_PATH):
        print(f"! missing bundle {BUNDLE_PATH}", file=sys.stderr)
        return 2

    bundle = Bundle(load_bundle(BUNDLE_PATH))
    profile_dates = {int(key): value for key, value in
                     (bundle.payload.get("profile_dates") or {}).items()}
    report = {
        "bundle_path": os.path.relpath(BUNDLE_PATH, ROOT),
        "bundle_meta": {
            "generated": bundle.payload.get("generated"),
            "service_end": bundle.payload.get("service_end"),
            "service_ends": bundle.payload.get("service_ends"),
            "profile_dates": bundle.payload.get("profile_dates"),
            "stops": len(bundle.stops),
            "routes": len(bundle.routes),
            "trips": len(bundle.trips),
            "shapes": len(bundle.shapes),
        },
        "feed_gaps": feed_gap_audit(feeds, profile_dates),
        "coverage": stop_coverage(feeds, bundle, profile_dates),
        "geometry": geometry_audit(feeds, bundle),
        "line2": line2_source_audit(feeds),
    }
    if args.live:
        report["live"] = live_join_audit(bundle)

    print("== Bundle ==")
    for key, value in report["bundle_meta"].items():
        print(f"{key}: {value}")
    print("\n== Feed field gaps ==")
    for gap in report["feed_gaps"]:
        print(f"{gap['feed']}: {gap['trips']} trips, blank direction {gap['blank_direction']}, "
              f"blank shape {gap['blank_shape']}, active services on profile dates "
              f"{gap['services_active_on_profile_dates']}/{gap['services_total']}, "
              f"calendar end {gap['calendar_end']}"
              + ("  (STALE BUS SCHEDULE)" if gap["stale_bus_schedule"] else ""))
    print_coverage(report["coverage"])
    print_known(report["coverage"])
    print_geometry(report["geometry"])
    print_line2(report["line2"])
    if "live" in report:
        print("\n== Live BusOne join ==")
        for key, value in report["live"].items():
            print(f"{key}: {value}")

    if args.json:
        with open(args.json, "w", encoding="utf-8") as handle:
            json.dump(report, handle, ensure_ascii=False, indent=2)
        print(f"\nwrote {args.json}")
    if args.markdown:
        with open(args.markdown, "w", encoding="utf-8") as handle:
            handle.write(render_markdown(report))
        print(f"wrote {args.markdown}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
