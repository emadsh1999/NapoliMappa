import XCTest
import CoreLocation
@testable import HowToGo

/// Regression tests for the Step 6 data-quality fixes (see docs/DATA-QUALITY.md).
/// They run against the real bundled `napoli_transit.json`, not a fixture, so
/// re-importing a raw feed that drops one of the fixes fails the suite.
final class TransitDataQualityTests: XCTestCase {
    private static let bundledStore: TransitStore = {
        if let url = Bundle.main.url(forResource: "napoli_transit", withExtension: "json"),
           let store = try? TransitStore(contentsOf: url) {
            return store
        }
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/napoli_transit.json")
        return try! TransitStore(contentsOf: url)
    }()

    private var store: TransitStore { Self.bundledStore }

    private struct RawGeometry: Decodable, Sendable {
        let shapes: [[[Double]]]
        let approximateShapes: [Int]

        enum CodingKeys: String, CodingKey {
            case shapes
            case approximateShapes = "approximate_shapes"
        }
    }

    /// Raw bundle fields the store does not expose (shape point counts and the
    /// approximate-shape marker list), decoded once for the geometry checks.
    private static let rawGeometry: RawGeometry = {
        let url: URL
        if let bundled = Bundle.main.url(forResource: "napoli_transit", withExtension: "json") {
            url = bundled
        } else {
            url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources/napoli_transit.json")
        }
        let data = try! Data(contentsOf: url)
        return try! JSONDecoder().decode(RawGeometry.self, from: data)
    }()

    private static var rawShapes: [[[Double]]] { rawGeometry.shapes }
    private static var rawApproximateShapes: [Int] { rawGeometry.approximateShapes }

    private func routeIndex(shortName: String, agency: String? = nil) throws -> Int {
        try XCTUnwrap(store.routes.firstIndex { route in
            route.shortName.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(shortName) == .orderedSame
                && (agency == nil || route.agency == agency)
        }, "route \(shortName) is missing from the bundle")
    }

    private func direction(_ routeIndex: Int, _ number: Int) throws -> RouteDirection {
        try XCTUnwrap(store.directions(for: routeIndex).first { $0.direction == number },
                      "route \(routeIndex) has no direction \(number)")
    }

    private func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    // MARK: Duplicate stop records

    func testDuplicateStopsWereMergedAndAliasesRemoved() throws {
        let stopIDs = Set(store.stops.map(\.id))
        for alias in ["ANM:4959", "ANM:6224", "ANM:6351"] {
            XCTAssertFalse(stopIDs.contains(alias), "\(alias) should have been merged away")
        }
        let expected: [(id: String, name: String)] = [
            ("ANM:4942", "COZZOLINO"),
            ("ANM:6220", "S. GIOACCHINO"),
            ("ANM:6347", "GARIBALDI")
        ]
        for entry in expected {
            let stop = try XCTUnwrap(store.stops.first { $0.id == entry.id }, "\(entry.id) is missing")
            XCTAssertEqual(stop.name, entry.name)
            XCTAssertNotNil(store.stops.firstIndex { $0.id == entry.id })
        }
    }

    func testEveryTripReferencesValidUniqueStopsInMonotonicShapeOrder() {
        var checkedEntryCount = 0
        for trip in store.trips {
            XCTAssertFalse(trip.stops.isEmpty)
            var seen = Set<Int>()
            var lastShapeIndex = -1
            let shapeIsValid = trip.shapeIndex >= 0 && trip.shapeIndex < Self.rawShapes.count
            XCTAssertTrue(shapeIsValid, "trip \(trip.externalID) has no shape (shape index \(trip.shapeIndex))")
            let pointCount = shapeIsValid ? Self.rawShapes[trip.shapeIndex].count : 0
            for entry in trip.stops {
                XCTAssertTrue(store.stops.indices.contains(entry.stopIndex),
                              "trip \(trip.externalID) references stop \(entry.stopIndex) outside the table")
                XCTAssertTrue(seen.insert(entry.stopIndex).inserted,
                              "trip \(trip.externalID) visits stop \(entry.stopIndex) twice")
                XCTAssertGreaterThanOrEqual(entry.shapeIndex, 0,
                                            "trip \(trip.externalID) still has a missing shape snap")
                XCTAssertGreaterThanOrEqual(entry.shapeIndex, lastShapeIndex,
                                            "trip \(trip.externalID) has a backward shape snap")
                XCTAssertLessThan(entry.shapeIndex, pointCount,
                                  "trip \(trip.externalID) snaps outside its shape")
                lastShapeIndex = entry.shapeIndex
                checkedEntryCount += 1
            }
        }
        XCTAssertEqual(checkedEntryCount, store.trips.reduce(0) { $0 + $1.stops.count })
    }

    // MARK: Head signs

    func testHeadsignsAreNeverEmptyOrJustTheRouteName() {
        for trip in store.trips {
            let text = trip.headsign.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(text.isEmpty, "trip \(trip.externalID) has an empty headsign")
            guard store.routes.indices.contains(trip.routeIndex) else { continue }
            let route = store.routes[trip.routeIndex]
            XCTAssertNotEqual(text.caseInsensitiveCompare(route.shortName), .orderedSame,
                              "trip \(trip.externalID) uses the route short name as headsign")
            XCTAssertNotEqual(text.caseInsensitiveCompare(route.longName), .orderedSame,
                              "trip \(trip.externalID) uses the route long name as headsign")
        }
        for (routeIndex, route) in store.routes.enumerated() {
            for direction in store.directions(for: routeIndex) {
                XCTAssertFalse(direction.headsign.trimmingCharacters(in: .whitespaces).isEmpty,
                               "route \(route.shortName) direction \(direction.direction) has no headsign")
            }
        }
    }

    // MARK: Dominant-pattern direction representatives

    func testCuratedDirectionRepresentativesReplaceRareBranchVariants() throws {
        let expectations: [(short: String, agency: String, direction: Int, stops: Int, headsign: String)] = [
            ("181", "ANM", 0, 29, "SCARLATTI"),
            ("175", "ANM", 0, 40, "BRIN - ATTESTAMENTO"),
            ("196", "ANM", 0, 36, "CALLAS"),
            ("201BR", "ANM", 1, 10, "TANUCCI")
        ]
        for expectation in expectations {
            let index = try routeIndex(shortName: expectation.short, agency: expectation.agency)
            let key = "\(index)-\(expectation.direction)"
            XCTAssertNotNil(store.directionRepresentatives[key],
                            "missing direction_representatives entry for \(expectation.short) \(key)")
            let direction = try direction(index, expectation.direction)
            XCTAssertEqual(direction.stopIndices.count, expectation.stops,
                           "\(expectation.short) dir \(expectation.direction) drew the wrong pattern")
            XCTAssertEqual(direction.headsign, expectation.headsign)
            XCTAssertGreaterThan(direction.shape.count, 2)
        }
    }

    func testSegmentShapeUsesTheSameRepresentativeAsTheDirection() throws {
        for short in ["181", "175", "196", "201BR"] {
            let index = try routeIndex(shortName: short)
            for directionNumber in [0, 1] {
                let direction = try direction(index, directionNumber)
                let from = try XCTUnwrap(direction.stopIndices.first)
                let to = try XCTUnwrap(direction.stopIndices.last)
                let segment = store.segmentShape(
                    routeIndex: index,
                    direction: directionNumber,
                    fromStopIndex: from,
                    toStopIndex: to
                )
                XCTAssertEqual(segment.count, direction.shape.count,
                               "segmentShape disagrees with the displayed shape for \(short) dir \(directionNumber)")
                XCTAssertGreaterThan(segment.count, 2)
            }
        }
    }

    // MARK: Line 2 station completeness

    func testLine2HasTwelveStationsInBothDirections() throws {
        let index = try routeIndex(shortName: "L2", agency: "TRENITALIA")
        let required = [
            "NAPOLI S.GIOVANNI BARRA",
            "NAPOLI GIANTURCO",
            "NAPOLI PIAZZA GARIBALDI",
            "PIAZZA CAVOUR",
            "NAPOLI MONTESANTO",
            "PIAZZA AMEDEO",
            "NAPOLI MERGELLINA",
            "NAPOLI PIAZZA LEOPARDI",
            "NAPOLI CAMPI FLEGREI",
            "CAVALLEGGERI AOSTA",
            "BAGNOLI AGNANO TERME",
            "POZZUOLI SOLFATARA"
        ]
        for directionNumber in [0, 1] {
            let direction = try direction(index, directionNumber)
            XCTAssertEqual(direction.stopIndices.count, 12)
            let names = direction.stopIndices.compactMap { store.stop(at: $0)?.name.uppercased() }
            XCTAssertEqual(Set(names), Set(required),
                           "L2 dir \(directionNumber) station set is incomplete")
        }
        let dir0 = try direction(index, 0)
        let dir1 = try direction(index, 1)
        XCTAssertEqual(dir0.headsign, "POZZUOLI SOLFATARA")
        XCTAssertEqual(dir1.headsign, "NAPOLI S.GIOVANNI BARRA")
    }

    func testLine2StationsArePresentInTheStationLayer() throws {
        let index = try routeIndex(shortName: "L2", agency: "TRENITALIA")
        let stations = StationIndex(store: store).stations
        let l2Stations = stations.filter { station in
            station.lines.contains { $0.routeIndex == index }
        }
        let required = [
            "NAPOLI S.GIOVANNI BARRA",
            "NAPOLI GIANTURCO",
            "NAPOLI PIAZZA GARIBALDI",
            "PIAZZA CAVOUR",
            "NAPOLI MONTESANTO",
            "PIAZZA AMEDEO",
            "NAPOLI MERGELLINA",
            "NAPOLI PIAZZA LEOPARDI",
            "NAPOLI CAMPI FLEGREI",
            "CAVALLEGGERI AOSTA",
            "BAGNOLI AGNANO TERME",
            "POZZUOLI SOLFATARA"
        ]
        let stationStopNames = Set(l2Stations.flatMap { station in
            station.stopIndices.compactMap { store.stop(at: $0)?.name.uppercased() }
        })
        for name in required {
            XCTAssertTrue(stationStopNames.contains(name),
                          "station layer has no L2 station for \(name)")
        }
    }

    // MARK: Rebuilt approximate rail shapes

    func testEAVRailDirectionsHaveDensifiedApproximateShapes() throws {
        let approximate = store.approximateShapeIndices
        XCTAssertEqual(approximate.count, 20)
        XCTAssertEqual(approximate, Set(Self.rawApproximateShapes))
        for shapeIndex in Self.rawApproximateShapes {
            let points = Self.rawShapes[shapeIndex].map {
                CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1])
            }
            XCTAssertGreaterThanOrEqual(points.count, 10)
            for (start, end) in zip(points, points.dropFirst()) {
                XCTAssertLessThanOrEqual(metres(start, end), 160,
                                         "approximate shape \(shapeIndex) has a \(Int(metres(start, end))) m segment")
            }
        }
        let eavRail = store.routes.indices.filter { index in
            store.routes[index].agency == "EAV" && store.routes[index].mode == .rail
        }
        XCTAssertEqual(eavRail.count, 10)
        for routeIndex in eavRail {
            let route = store.routes[routeIndex]
            XCTAssertEqual(store.directions(for: routeIndex).count, 2,
                           "EAV route \(route.shortName) lost a direction")
            for direction in store.directions(for: routeIndex) {
                let shape = direction.shape
                XCTAssertGreaterThanOrEqual(shape.count, 10,
                                            "\(route.shortName) dir \(direction.direction) is too coarse")
                var longest: CLLocationDistance = 0
                for (start, end) in zip(shape, shape.dropFirst()) {
                    longest = max(longest, metres(start, end))
                }
                XCTAssertLessThanOrEqual(longest, 160,
                                         "\(route.shortName) dir \(direction.direction) has a \(Int(longest)) m segment")
            }
        }
    }

    func testTripsUsingApproximateShapesHaveMonotonicSnapsInsideTheShape() throws {
        let approximate = store.approximateShapeIndices
        XCTAssertFalse(approximate.isEmpty)
        var checked = 0
        for trip in store.trips where approximate.contains(trip.shapeIndex) {
            let pointCount = Self.rawShapes[trip.shapeIndex].count
            var last = -1
            for entry in trip.stops {
                XCTAssertGreaterThanOrEqual(entry.shapeIndex, last,
                                            "approximate-shape trip \(trip.externalID) has a backward snap")
                XCTAssertLessThan(entry.shapeIndex, pointCount,
                                  "approximate-shape trip \(trip.externalID) snaps outside its shape")
                last = entry.shapeIndex
            }
            XCTAssertGreaterThanOrEqual(trip.stops.first?.shapeIndex ?? -1, 0)
            XCTAssertGreaterThanOrEqual(trip.stops.last?.shapeIndex ?? -1, 0)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0)
    }
}
