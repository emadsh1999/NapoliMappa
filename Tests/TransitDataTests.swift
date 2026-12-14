import XCTest
import CoreLocation
@testable import HowToGo

/// Checks the generated bundle, not a hand-written fixture. These tests are the
/// guard against the round-1 report that Cumana/EAV stations disappeared and
/// against a bundle that silently keeps unreachable stop records.
final class TransitDataTests: XCTestCase {
    private static let bundledStore: TransitStore = {
        if let url = Bundle.main.url(forResource: "napoli_transit", withExtension: "json"),
           let store = try? TransitStore(contentsOf: url) {
            return store
        }
        // Unit tests run on the developer machine/CI, where the generated
        // bundle is two directories up from the test file.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/napoli_transit.json")
        return try! TransitStore(contentsOf: url)
    }()

    private var store: TransitStore { Self.bundledStore }

    // MARK: Known stations

    /// Real station coordinates used by the acceptance cases and by the
    /// operator/OSM data. Each must have a bundled stop within 150 m.
    func testKnownStationsHaveAStopWithin150m() {
        let stations: [(String, Double, Double)] = [
            // Cumana
            ("Montesanto", 40.84705, 14.24533),
            ("Corso Vittorio Emanuele", 40.83655, 14.22106),
            ("Fuorigrotta", 40.82801, 14.20164),
            ("Mostra", 40.82469, 14.19321),
            ("Edenlandia", 40.82034, 14.18354),
            ("Agnano", 40.81782, 14.17654),
            ("Bagnoli", 40.81518, 14.16682),
            ("Dazio", 40.81729, 14.16000),
            ("Gerolomini", 40.82065, 14.13530),
            ("Pozzuoli", 40.82478, 14.12143),
            ("Lucrino", 40.82924, 14.08351),
            ("Arco Felice", 40.83289, 14.10147),
            ("Torregaveta", 40.81164, 14.04526),
            // Circumflegrea
            ("Soccavo", 40.84391, 14.20091),
            ("Rione Traiano", 40.84514, 14.19411),
            ("Pianura", 40.85601, 14.16281),
            ("La Trencia", 40.85417, 14.17165),
            ("Pisani", 40.86523, 14.14352),
            ("Quarto Centro", 40.88005, 14.14519),
            ("Quarto", 40.88024, 14.13624),
            // Metro Line 1 / Line 6 / funiculars
            ("Garibaldi", 40.85266, 14.26905),
            ("Duomo", 40.84839, 14.26158),
            ("Università", 40.84347, 14.25605),
            ("Toledo", 40.84223, 14.24879),
            ("Dante", 40.84734, 14.24899),
            ("Municipio", 40.84024, 14.25292),
            ("Vanvitelli", 40.84439, 14.23602),
            ("Medaglie d'Oro", 40.84937, 14.23180),
            // Line 2 stations already inside the current bus/metro data.
            ("Cavalleggeri d'Aosta", 40.81864, 14.18569),
            ("Napoli Campi Flegrei", 40.82179, 14.19466),
            ("Napoli Mergellina", 40.83086, 14.21866),
            ("Piazza Amedeo", 40.83782, 14.23298),
            ("Piazza Cavour", 40.85455, 14.25519),
            ("Napoli Gianturco", 40.85325, 14.28822)
        ]

        for (name, latitude, longitude) in stations {
            let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            let nearby = store.stops(near: coordinate, within: 150)
            XCTAssertFalse(nearby.isEmpty, "no bundled stop within 150 m of \(name)")
            if let nearest = store.nearestStopIndex(to: coordinate) {
                let stop = store.stops[nearest]
                let distance = CLLocation(latitude: latitude, longitude: longitude)
                    .distance(from: CLLocation(latitude: stop.latitude, longitude: stop.longitude))
                XCTAssertLessThanOrEqual(distance, 150, "nearest stop to \(name) is \(stop.name) at \(Int(distance)) m")
            } else {
                XCTFail("nearestStopIndex returned nil for \(name)")
            }
        }
    }

    func testNearestStopLookupPicksTheClosestStop() throws {
        // Exact station ids avoid the many direction/platform names that share
        // a substring such as “Montesanto” or “Bagnoli”.
        let ids = ["EAV:6801", "EAV:6803", "ANM:1054", "ANM:5001", "EAV:6811"]
        for id in ids {
            let stop = try XCTUnwrap(store.stops.first { $0.id == id }, "missing \(id)")
            let coordinate = stop.coordinate
            let nearestIndex = try XCTUnwrap(store.nearestStopIndex(to: coordinate))
            let nearest = store.stops[nearestIndex]
            let distance = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                .distance(from: CLLocation(latitude: nearest.latitude, longitude: nearest.longitude))
            XCTAssertLessThanOrEqual(distance, 1, "\(id) nearest is \(nearest.name) at \(distance) m")
            XCTAssertTrue(store.stops(near: coordinate, within: 150).contains { $0.index == nearestIndex })
        }
    }

    // MARK: Served stops

    func testEveryBundledStopIsServedByAtLeastOneTrip() {
        for (index, stop) in store.stops.enumerated() {
            XCTAssertFalse(
                store.tripIndices(serving: index).isEmpty,
                "\(stop.name) (\(stop.id)) has no trip in the bundle"
            )
        }
    }

    func testCumanaKeepsEveryReportedStationAndBothDirections() throws {
        let routeIndex = try XCTUnwrap(store.routes.firstIndex {
            $0.shortName.trimmingCharacters(in: .whitespaces) == "9"
                && $0.longName.localizedCaseInsensitiveContains("Torregaveta")
        })
        let directions = store.directions(for: routeIndex)
        XCTAssertEqual(directions.count, 2, "Cumana directions collapsed into one")

        let required = [
            "Fuorigrotta", "Mostra", "Edenlandia", "Agnano",
            "Bagnoli", "Dazio", "Gerolomini"
        ]
        for direction in directions {
            let names = direction.stopIndices.compactMap { store.stop(at: $0)?.name }
            for station in required {
                XCTAssertTrue(
                    names.contains(station),
                    "direction \(direction.direction) is missing \(station): \(names)"
                )
            }
        }
    }

    func testPhlegraeanCorridorIsInTheBundle() {
        for name in ["Pozzuoli", "Lucrino", "Arco felice", "Torregaveta", "Licola"] {
            XCTAssertTrue(
                store.stops.contains { $0.name.localizedCaseInsensitiveContains(name) },
                "\(name) is missing from the bundle"
            )
        }
    }
}
