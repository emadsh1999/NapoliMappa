import XCTest
import CoreLocation
@testable import HowToGo

/// Acceptance case from round 2: Metro Line 2 must exist and a Phlegraean
/// origin must reach the historic centre with it, through the normal policy.
final class Line2AcceptanceTests: XCTestCase {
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

    func testLine2IsImportedAsAMetroWithBothDirections() throws {
        let routeIndex = try XCTUnwrap(store.routes.firstIndex {
            $0.shortName.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("L2") == .orderedSame
        }, "Line 2 is missing")
        let route = store.routes[routeIndex]
        XCTAssertEqual(route.mode, .metro)
        XCTAssertEqual(route.agency, "TRENITALIA")
        XCTAssertTrue(route.longName.localizedCaseInsensitiveContains("linea 2"))

        let directions = store.directions(for: routeIndex)
        XCTAssertEqual(directions.count, 2)
        for direction in directions {
            let names = direction.stopIndices.compactMap { store.stop(at: $0)?.name.uppercased() }
            for required in [
                "NAPOLI CAMPI FLEGREI",
                "NAPOLI PIAZZA LEOPARDI",
                "NAPOLI MERGELLINA",
                "PIAZZA AMEDEO",
                "NAPOLI MONTESANTO",
                "PIAZZA CAVOUR",
                "NAPOLI PIAZZA GARIBALDI",
                "NAPOLI GIANTURCO",
                "NAPOLI S.GIOVANNI BARRA"
            ] {
                XCTAssertTrue(names.contains(required), "direction \(direction.direction) is missing \(required)")
            }
        }
    }

    func testCampiFlegreiToCentroStoricoUsesLine2AndSurvivesPolicy() throws {
        let routeIndex = try XCTUnwrap(store.routes.firstIndex {
            $0.shortName.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("L2") == .orderedSame
        })

        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 16
        components.hour = 10
        components.minute = 0
        let now = try XCTUnwrap(TransitClock.calendar.date(from: components))

        let destination = RoutePlace(
            id: "acceptance-centro-storico",
            name: "Centro Storico",
            subtitle: nil,
            coordinate: CLLocationCoordinate2D(latitude: 40.8497, longitude: 14.2563),
            stopIndex: nil,
            isTransitStop: false
        )
        let journeys = TransitJourneyPlanner.plan(
            store: store,
            origin: CLLocationCoordinate2D(latitude: 40.8279, longitude: 14.1893),
            destination: destination,
            now: now,
            history: TravelHistory(defaults: UserDefaults(suiteName: "line2-acceptance")!),
            scorer: PreferenceScorer()
        )

        XCTAssertFalse(journeys.isEmpty, "no journey found for the acceptance case")
        let withLine2 = journeys.filter { journey in
            journey.rideLegs.contains { $0.routeIndex == routeIndex }
        }
        XCTAssertFalse(
            withLine2.isEmpty,
            "no offer uses Line 2: \(journeys.map { $0.rideLegs.compactMap(\.routeShortName) })"
        )

        // The corridor is not served by Line 2 alone: the acceptance trip must
        // be able to reach it from another operator's line and survive the
        // same policy.
        XCTAssertTrue(
            withLine2.contains { journey in
                journey.rideLegs.contains { leg in
                    guard let index = leg.routeIndex else { return false }
                    return store.routes[index].agency != "TRENITALIA"
                }
            },
            "no Line 2 offer connects to another operator"
        )

        let sensible = SensibleRoutePolicy.filter(journeys, store: store)
        XCTAssertTrue(
            sensible.contains { journey in
                journey.rideLegs.contains { $0.routeIndex == routeIndex }
            },
            "Line 2 was removed by SensibleRoutePolicy"
        )
    }
}
