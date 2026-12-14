import XCTest
import CoreLocation
@testable import HowToGo

/// Regression tests for the round-1 report that full-line geometry was drawn
/// as a backwards loop or a straight line. They run against the generated
/// bundle, so a bad `build_transit_data.py` run fails the suite.
final class TransitGeometryTests: XCTestCase {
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

    /// Route 151 was the route named in the report. Both directions must have
    /// real street geometry from their first to their last stop.
    func testRoute151HasMonotonicFullLineGeometry() throws {
        let routeIndex = try XCTUnwrap(routeIndex(shortName: "151"), "route 151 missing")
        let directions = store.directions(for: routeIndex)
        XCTAssertEqual(directions.count, 2, "route 151 lost a direction")

        for direction in directions {
            let name = "151 dir \(direction.direction)"
            XCTAssertGreaterThan(direction.shape.count, 10, "\(name) has no usable shape")
            assertNoRepeatedPoints(direction.shape, label: name)
            assertEndpoints(direction.shape, match: direction.stopIndices, label: name)
        }

        let forward = try XCTUnwrap(directions.first { $0.direction == 0 })
        let reverse = try XCTUnwrap(directions.first { $0.direction == 1 })
        XCTAssertGreaterThan(
            distance(try XCTUnwrap(forward.shape.first), try XCTUnwrap(reverse.shape.first)),
            50,
            "both directions start at the same place"
        )
        XCTAssertNotEqual(forward.shape.count, reverse.shape.count, "both directions share a slice")
    }

    /// The ANM routes named in the geometry audit must not regress either.
    func testReportedAnmRoutesHaveMonotonicShapeIndices() throws {
        let names = ["151", "169", "R5", "612", "C31", "147", "128", "633",
                     "412", "421", "C21", "191", "143"]
        for name in names {
            guard let routeIndex = routeIndex(shortName: name) else { continue }
            var shapedTrips = 0
            for direction in store.directions(for: routeIndex) {
                let trips = store.trips(routeIndex: routeIndex, direction: direction.direction)
                for trip in trips where trip.shapeIndex >= 0 {
                    shapedTrips += 1
                    let indices = trip.stops.map(\.shapeIndex).filter { $0 >= 0 }
                    for (a, b) in zip(indices, indices.dropFirst()) {
                        XCTAssertLessThanOrEqual(
                            a, b,
                            "route \(name) dir \(direction.direction) trip \(trip.externalID) goes backwards from \(a) to \(b)"
                        )
                    }
                }
            }
            XCTAssertGreaterThan(shapedTrips, 0, "route \(name) has no shaped trips")
        }
    }

    /// A cheap data-wide guard: the builder's monotonic assignment must hold
    /// for every bundled trip, not just the routes above.
    func testNoBundledTripHasBackwardShapeIndices() {
        var checked = 0
        for trip in store.trips where trip.shapeIndex >= 0 {
            let indices = trip.stops.map(\.shapeIndex).filter { $0 >= 0 }
            checked += 1
            XCTAssertFalse(
                zip(indices, indices.dropFirst()).contains { $0 > $1 },
                "trip \(trip.externalID) has backward shape indices \(indices)"
            )
        }
        XCTAssertGreaterThan(checked, 10_000, "too few shaped trips to be a useful check")
    }

    /// The live feed has no shape id. A vehicle far from the scheduled trip's
    /// shape must not inherit that trip's countdown.
    func testLiveVehicleOffTheScheduledShapeIsRejected() throws {
        let routeIndex = try XCTUnwrap(routeIndex(shortName: "151"))
        let direction = try XCTUnwrap(store.directions(for: routeIndex).first)
        let trip = try XCTUnwrap(
            store.trips(routeIndex: routeIndex, direction: direction.direction)
                .max(by: { $0.stops.count < $1.stops.count })
        )
        let onShape = direction.shape[direction.shape.count / 2]
        XCTAssertTrue(store.tripShapeMatches(trip, coordinate: onShape))

        let offShape = CLLocationCoordinate2D(
            latitude: onShape.latitude + 0.02,
            longitude: onShape.longitude
        )
        XCTAssertFalse(store.tripShapeMatches(trip, coordinate: offShape))
    }

    // MARK: Helpers

    private func routeIndex(shortName: String) -> Int? {
        store.routes.firstIndex {
            $0.shortName.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(shortName) == .orderedSame
        }
    }

    private func assertNoRepeatedPoints(_ shape: [CLLocationCoordinate2D], label: String) {
        XCTAssertGreaterThan(shape.count, 1, "\(label) shape is empty")
        // A shape is a polyline; this checks the line never jumps back to the
        // exact previous point, which would indicate duplicated/corrupt data.
        var duplicates = 0
        for (a, b) in zip(shape, shape.dropFirst()) where a.latitude == b.latitude && a.longitude == b.longitude {
            duplicates += 1
        }
        XCTAssertEqual(duplicates, 0, "\(label) shape repeats \(duplicates) points")
    }

    private func assertEndpoints(
        _ shape: [CLLocationCoordinate2D],
        match stopIndices: [Int],
        label: String
    ) {
        guard let firstStop = stopIndices.first.flatMap({ store.stopCoordinate(at: $0) }),
              let lastStop = stopIndices.last.flatMap({ store.stopCoordinate(at: $0) }),
              let first = shape.first,
              let last = shape.last else {
            return XCTFail("\(label) has no endpoints")
        }
        XCTAssertLessThanOrEqual(distance(first, firstStop), 250, "\(label) starts far from its first stop")
        XCTAssertLessThanOrEqual(distance(last, lastStop), 250, "\(label) ends far from its last stop")
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
