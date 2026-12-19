#!/usr/bin/env python3
"""Regression tests for the transit data validator and override fixer.

Run with:  python3 -m unittest scripts/test_validate_transit_data.py -v
       or  python3 scripts/test_validate_transit_data.py
"""

import copy
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(SCRIPTS)
if SCRIPTS not in sys.path:
    sys.path.insert(0, SCRIPTS)

import apply_route_overrides as fixer  # noqa: E402
import validate_transit_data as validator  # noqa: E402

BUNDLE = os.path.join(ROOT, "Resources", "napoli_transit.json")
OVERRIDES = os.path.join(ROOT, "Resources", "route_overrides.json")
GTFS = os.path.join(ROOT, "GTFS")


def load_json(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def counts(findings):
    result = {}
    for finding in findings:
        key = (finding["severity"], finding["code"])
        result[key] = result.get(key, 0) + 1
    return result


class ValidatorOnRealBundleTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.bundle = load_json(BUNDLE)
        cls.overrides = load_json(OVERRIDES)

    def test_real_bundle_passes_with_expected_numbers(self):
        findings, stats, directions = validator.validate_bundle(self.bundle, self.overrides)
        error_counts = {key: value for key, value in counts(findings).items() if key[0] == "error"}
        self.assertEqual(error_counts, {}, f"unexpected errors: {error_counts}")

        self.assertEqual(stats["stops"], 2437)
        self.assertEqual(stats["routes"], 122)
        self.assertEqual(stats["trips"], 23042)
        self.assertEqual(stats["shapes"], 275)
        self.assertEqual(stats["approximate_shapes"], 20)
        self.assertEqual(stats["headsigns"], 172)
        self.assertEqual(stats["inactive_trips"], 121)
        self.assertEqual(stats["fallback_directions"], 0)
        self.assertEqual(stats["short_shuttle_directions"], 10)
        self.assertEqual(stats["directions_with_rare_representative"], 1)
        self.assertEqual(len(directions), 241)

        by_code = counts(findings)
        self.assertEqual(by_code.get(("warning", "sparse_shape_segment")), 29)
        self.assertEqual(by_code.get(("warning", "variant_stop_off_corridor")), 9)
        self.assertEqual(by_code.get(("warning", "missing_stop_shape_snap"), 0), 0)
        self.assertEqual(by_code.get(("warning", "trip_missing_shape"), 0), 0)
        self.assertEqual(by_code.get(("info", "short_shuttle_shape")), 10)
        self.assertEqual(by_code.get(("info", "out_of_bbox_headsign")), 7)
        self.assertEqual(by_code.get(("info", "direction_representative_full_coverage")), 1)

    def test_curated_representatives_are_on_the_expected_lines(self):
        directions = validator.build_directions(self.bundle)
        expected = {
            "23-0": (29, "SCARLATTI"),
            "50-0": (40, "BRIN - ATTESTAMENTO"),
            "51-0": (36, "CALLAS"),
            "56-1": (10, "TANUCCI"),
            "121-1": (12, "NAPOLI S.GIOVANNI BARRA"),
        }
        for key, (stop_count, headsign) in expected.items():
            route_text, direction_text = key.split("-")
            direction = directions[(int(route_text), int(direction_text))]
            self.assertEqual(len(direction["stop_indices"]), stop_count, key)
            self.assertEqual(direction["headsign"], headsign, key)

    def test_line2_has_twelve_stations_in_both_directions(self):
        bundle = self.bundle
        route_index = next(
            index for index, route in enumerate(bundle["routes"])
            if route[1] == "L2" and route[5] == "TRENITALIA"
        )
        required = {
            "NAPOLI S.GIOVANNI BARRA", "NAPOLI GIANTURCO", "NAPOLI PIAZZA GARIBALDI",
            "PIAZZA CAVOUR", "NAPOLI MONTESANTO", "PIAZZA AMEDEO", "NAPOLI MERGELLINA",
            "NAPOLI PIAZZA LEOPARDI", "NAPOLI CAMPI FLEGREI", "CAVALLEGGERI AOSTA",
            "BAGNOLI AGNANO TERME", "POZZUOLI SOLFATARA",
        }
        directions = validator.build_directions(bundle)
        for direction_number in (0, 1):
            direction = directions[(route_index, direction_number)]
            self.assertEqual(len(direction["stop_indices"]), 12)
            names = {bundle["stops"][index][1].upper() for index in direction["stop_indices"]}
            self.assertEqual(names, required)
        _, stations = validator.build_stations(bundle)
        l2_station_names = {
            bundle["stops"][stop_index][1].upper()
            for station in stations
            if any(line_route == route_index for line_route, _ in station["lines"])
            for stop_index in station["stop_indices"]
        }
        self.assertTrue(required.issubset(l2_station_names),
                        f"station layer is missing {required - l2_station_names}")

    def test_rebuilt_eav_rail_directions_are_approximate_and_densified(self):
        bundle = self.bundle
        approximate = set(bundle["approximate_shapes"])
        self.assertEqual(len(approximate), 20)
        self.assertEqual(sorted(approximate), list(range(255, 275)))
        for shape_index in sorted(approximate):
            points = bundle["shapes"][shape_index]
            self.assertGreaterEqual(len(points), 10)
            longest = max(
                validator.haversine(a, b) for a, b in zip(points, points[1:])
            )
            self.assertLessEqual(longest, 160.0, f"shape {shape_index}: {longest:.1f} m")
        directions = validator.build_directions(bundle)
        eav_rail = [
            index for index, route in enumerate(bundle["routes"])
            if route[3] == "rail" and route[5] == "EAV"
        ]
        self.assertEqual(len(eav_rail), 10)
        for route_index in eav_rail:
            for direction_number in (0, 1):
                direction = directions[(route_index, direction_number)]
                self.assertEqual(direction["representative"][3] in approximate, True)
                self.assertGreaterEqual(len(direction["shape"]), 10)
                self.assertIsNone(direction["fallback_reason"])

    def test_every_stop_snap_is_present_and_monotonic(self):
        bundle = self.bundle
        shapes = bundle["shapes"]
        missing = 0
        backward = 0
        for trip in bundle["trips"]:
            shape = shapes[trip[3]]
            last = -1
            for entry in trip[5]:
                point_index = entry[2]
                if point_index < 0:
                    missing += 1
                    continue
                if point_index < last or point_index >= len(shape):
                    backward += 1
                last = point_index
        self.assertEqual(missing, 0)
        self.assertEqual(backward, 0)

    def test_all_headsigns_are_non_empty_and_not_route_names(self):
        bundle = self.bundle
        routes = bundle["routes"]
        headsigns = bundle["headsigns"]
        for trip in bundle["trips"]:
            route = routes[trip[0]]
            text = headsigns[trip[2]].strip()
            self.assertTrue(text, f"trip {trip[6]} has an empty headsign")
            self.assertNotEqual(text.casefold(), route[1].strip().casefold(), trip[6])
            self.assertNotEqual(text.casefold(), route[2].strip().casefold(), trip[6])

    def test_removing_representatives_reintroduces_rare_variant_errors(self):
        bundle = copy.deepcopy(self.bundle)
        bundle.pop("direction_representatives")
        findings, _, _ = validator.validate_bundle(bundle, self.overrides)
        by_code = counts(findings)
        self.assertEqual(by_code.get(("error", "direction_rare_variant_representative")), 4)

    def test_wrong_headsign_is_an_error_with_route_direction_issue_fix(self):
        bundle = copy.deepcopy(self.bundle)
        trip = next(
            trip for trip in bundle["trips"]
            if bundle["routes"][trip[0]][1] == "181" and len(trip[5]) == 29
        )
        bundle["headsigns"][trip[2]] = "NOWHERE SPECIAL"
        findings, _, _ = validator.validate_bundle(bundle, self.overrides)
        matches = [
            finding for finding in findings
            if finding["code"] == "headsign_terminal_mismatch"
            and finding.get("route_index") == trip[0]
        ]
        self.assertTrue(matches)
        finding = matches[0]
        for key in ("route_index", "short_name", "mode", "agency", "direction", "message", "fix"):
            self.assertIn(key, finding)
        self.assertEqual(finding["route_index"], trip[0])
        self.assertEqual(finding["direction"], trip[1])

    def test_missing_station_snap_and_trip_shape_are_reported(self):
        bundle = copy.deepcopy(self.bundle)
        trip = next(trip for trip in bundle["trips"] if trip[3] >= 0 and trip[5][0][2] >= 0)
        trip[5][0][2] = -1
        findings, _, _ = validator.validate_bundle(bundle, self.overrides)
        self.assertTrue(any(
            finding["code"] == "missing_stop_shape_snap" and finding["severity"] == "warning"
            for finding in findings
        ))

        bundle = copy.deepcopy(self.bundle)
        trip = next(trip for trip in bundle["trips"] if trip[3] >= 0)
        trip[3] = -1
        findings, _, _ = validator.validate_bundle(bundle, self.overrides)
        by_code = counts(findings)
        self.assertGreaterEqual(by_code.get(("error", "invalid_stop_shape_snap"), 0), 1)
        self.assertGreaterEqual(by_code.get(("warning", "trip_missing_shape"), 0), 1)

    def test_missing_configured_required_station_is_an_error(self):
        overrides = copy.deepcopy(self.overrides)
        overrides["station_completeness"][0]["required_stations"].append("FALSA STAZIONE")
        findings, _, _ = validator.validate_bundle(self.bundle, overrides)
        matches = [
            finding for finding in findings
            if finding["code"] == "rail_route_missing_station"
            and finding.get("details", {}).get("station") == "FALSA STAZIONE"
        ]
        self.assertEqual(len(matches), 1)
        self.assertEqual(matches[0]["severity"], "error")
        self.assertIn("route_index", matches[0])

    def test_print_report_shows_route_direction_issue_and_fix(self):
        bundle = copy.deepcopy(self.bundle)
        trip = next(
            trip for trip in bundle["trips"]
            if len(trip[5]) >= 4
            and trip[3] >= 0
            and all(entry[2] >= 0 for entry in trip[5])
        )
        trip[5][len(trip[5]) // 2][2] = -1
        findings, stats, _ = validator.validate_bundle(bundle, self.overrides)
        import io
        from contextlib import redirect_stdout
        buffer = io.StringIO()
        with redirect_stdout(buffer):
            validator.print_report(findings, stats, "bundle.json")
        text = buffer.getvalue()
        self.assertIn("[WARNING] missing_stop_shape_snap route", text)
        self.assertIn("dir ", text)
        self.assertIn("issue:", text)
        self.assertIn("fix:", text)
        self.assertIn("RESULT: PASS", text)


class ValidatorCLITests(unittest.TestCase):
    def run_cli(self, *args):
        return subprocess.run(
            [sys.executable, os.path.join(SCRIPTS, "validate_transit_data.py"), *args],
            capture_output=True, text=True, check=False,
        )

    def test_cli_real_bundle_exits_zero_and_json_is_machine_readable(self):
        result = self.run_cli("--bundle", BUNDLE, "--json")
        self.assertEqual(result.returncode, 0, result.stderr)
        payload = json.loads(result.stdout)
        self.assertEqual(payload["summary"]["errors"], 0)
        self.assertEqual(payload["stats"]["approximate_shapes"], 20)
        self.assertEqual(payload["stats"]["directions"], 241)
        self.assertTrue(payload["findings"])

    def test_cli_broken_bundle_exits_one(self):
        with tempfile.TemporaryDirectory() as directory:
            broken_path = os.path.join(directory, "broken.json")
            with open(BUNDLE, encoding="utf-8") as handle:
                broken = json.load(handle)
            trip = next(trip for trip in broken["trips"] if trip[3] >= 0)
            route = broken["routes"][trip[0]]

            # Point the first stop of a trip at the wrong terminal headsign.
            broken["headsigns"][trip[2]] = "NOWHERE SPECIAL"
            with open(broken_path, "w", encoding="utf-8") as handle:
                json.dump(broken, handle)
            result = self.run_cli("--bundle", broken_path, "--json")
            self.assertEqual(result.returncode, 1)
            payload = json.loads(result.stdout)
            self.assertGreater(payload["summary"]["errors"], 0)
            codes = {finding["code"] for finding in payload["findings"]}
            self.assertIn("headsign_terminal_mismatch", codes)
            self.assertIn(route[1], [finding.get("short_name") for finding in payload["findings"]])


class FixerTests(unittest.TestCase):
    def test_fixer_is_an_idempotent_no_op_on_the_committed_bundle(self):
        with tempfile.TemporaryDirectory() as directory:
            copy_path = os.path.join(directory, "napoli_transit.json")
            shutil.copyfile(BUNDLE, copy_path)
            with open(BUNDLE, "rb") as handle:
                before = handle.read()
            summary = fixer.apply_overrides(copy_path, OVERRIDES, GTFS)
            with open(copy_path, "rb") as handle:
                after = handle.read()
        self.assertEqual(summary["merged_duplicate_stops"], 0)
        self.assertEqual(summary["added_stops"], 0)
        self.assertEqual(summary["added_trips"], 0)
        self.assertEqual(summary["added_shapes"], 0)
        self.assertEqual(summary["normalized_headsigns"], 0)
        self.assertEqual(summary["resnapped_stops"], {"changed": 0, "remaining": 0})
        self.assertEqual(summary["rebuilt_shapes"], [])
        self.assertEqual(before, after)

    def test_duplicate_stop_merge_remaps_trips_and_is_rerunnable(self):
        data = {
            "stops": [
                ["A:1", "DUOMO", 40.84, 14.25],
                ["A:2", "DUOMO", 40.84001, 14.25001],
                ["A:3", "TOLEDO", 40.842, 14.249],
            ],
            "trips": [
                [0, 0, 0, 0, 7, [[0, 0, 0], [2, 60, 1]], "t0"],
                [0, 1, 0, 0, 7, [[1, 0, 0], [2, 60, 1]], "t1"],
            ],
        }
        merges = [{"alias": "A:2", "canonical": "A:1"}]
        self.assertEqual(fixer.merge_duplicate_stops(data, merges), 1)
        self.assertEqual([stop[0] for stop in data["stops"]], ["A:1", "A:3"])
        self.assertEqual(data["trips"][0][5][0][0], 0)
        self.assertEqual(data["trips"][1][5][0][0], 0)
        self.assertEqual(data["trips"][1][5][1][0], 1)
        # Re-running the merge on the already-fixed data must not fail.
        self.assertEqual(fixer.merge_duplicate_stops(data, merges), 0)

    def test_resnap_assigns_only_missing_entries_inside_monotonic_bounds(self):
        # Shape: 3 vertices ~1.1 km apart. Stops sit near vertex 0 and vertex 2;
        # the middle stop is closest to vertex 1 but was left at -1.
        data = {
            "stops": [
                ["s0", "A", 40.8500, 14.2500],
                ["s1", "B", 40.8590, 14.2500],
                ["s2", "C", 40.8700, 14.2500],
            ],
            "shapes": [[
                [40.8500, 14.2500],
                [40.8600, 14.2500],
                [40.8700, 14.2500],
            ]],
            "trips": [[0, 0, 0, 0, 7, [[0, 0, 0], [1, 60, -1], [2, 120, 2]], "t"]],
        }
        summary = fixer.resnap_unassigned_stops(data, {"max_vertex_metres": 1000})
        self.assertEqual(summary, {"changed": 1, "remaining": 0})
        self.assertEqual([entry[2] for entry in data["trips"][0][5]], [0, 1, 2])
        # Idempotent on the second run.
        self.assertEqual(
            fixer.resnap_unassigned_stops(data, {"max_vertex_metres": 1000}),
            {"changed": 0, "remaining": 0},
        )

    def test_normalize_headsigns_replaces_empty_and_route_names(self):
        data = {
            "routes": [["R:1", "R1", "Linea Uno", "bus", "#000000", "ANM"]],
            "stops": [
                ["s0", "PARTENZA", 40.85, 14.25],
                ["s1", "CAPOLINEA", 40.86, 14.25],
            ],
            "headsigns": ["", "R1", "Already fine"],
            "trips": [
                [0, 0, 0, 0, 7, [[0, 0, 0], [1, 60, 1]], "a"],
                [0, 0, 1, 0, 7, [[0, 0, 0], [1, 60, 1]], "b"],
                [0, 0, 0, 0, 7, [[0, 0, 0], [1, 60, 1]], "c"],
            ],
        }
        self.assertEqual(fixer.normalize_headsigns(data), 3)
        for trip in data["trips"]:
            self.assertEqual(data["headsigns"][trip[2]], "CAPOLINEA")
        self.assertEqual(fixer.normalize_headsigns(data), 0)

    def test_geometric_helpers(self):
        # A point 0.001° east of the vertical segment is ~84.2 m away.
        self.assertAlmostEqual(
            validator.distance_to_segment(
                (40.850, 14.251), (40.850, 14.25), (40.860, 14.25)
            ),
            84.2, delta=1.0,
        )
        # A point beyond the segment end is clamped to the endpoint.
        self.assertAlmostEqual(
            validator.distance_to_segment(
                (40.862, 14.25), (40.850, 14.25), (40.860, 14.25)
            ),
            222.6, delta=1.0,
        )
        shape = [[40.850, 14.25], [40.855, 14.25], [40.860, 14.25]]
        trip = [0, 0, 0, 0, 7, [[0, 0, 0], [1, 60, 1], [2, 120, 2]], "t"]
        points, reason = validator.shape_slice(trip, [shape])
        self.assertEqual(len(points), 3)
        self.assertIsNone(reason)
        backward = [0, 0, 0, 0, 7, [[0, 0, 0], [1, 60, 2], [2, 120, 1]], "t"]
        self.assertEqual(validator.shape_slice(backward, [shape]), ([], "backward_shape_index"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
