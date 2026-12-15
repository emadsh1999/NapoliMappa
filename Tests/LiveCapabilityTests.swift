import XCTest
import CoreLocation
@testable import HowToGo

/// One rule: only ANM surface buses may claim live data.
final class LiveCapabilityTests: XCTestCase {
    private func route(_ mode: TransitMode, agency: String) -> TransitRoute {
        TransitRoute(
            id: "\(agency):test-\(mode.rawValue)",
            shortName: "T",
            longName: "Test",
            mode: mode,
            colorHex: nil,
            agency: agency
        )
    }

    func testAnmBusAndTrolleybusAreLive() {
        XCTAssertTrue(LiveCapability.supports(route(.bus, agency: "ANM")))
        XCTAssertTrue(LiveCapability.supports(route(.trolleybus, agency: "ANM")))
    }

    func testMetroRailTramAndFunicularAreNotLive() {
        XCTAssertFalse(LiveCapability.supports(route(.metro, agency: "ANM")))
        XCTAssertFalse(LiveCapability.supports(route(.rail, agency: "ANM")))
        XCTAssertFalse(LiveCapability.supports(route(.tram, agency: "ANM")))
        XCTAssertFalse(LiveCapability.supports(route(.funicular, agency: "ANM")))
    }

    func testAnotherOperatorsBusIsNotLive() {
        XCTAssertFalse(LiveCapability.supports(route(.bus, agency: "EAV")))
        XCTAssertFalse(LiveCapability.supports(route(.bus, agency: "TRENITALIA")))
    }

    func testBundledLine2IsNotLive() throws {
        let store = try bundledStore()
        let routeIndex = try XCTUnwrap(store.routes.firstIndex {
            $0.shortName.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("L2") == .orderedSame
        })
        XCTAssertFalse(LiveCapability.supports(routeIndex: routeIndex, store: store))

        let leg = TransitJourneyLeg.ride(
            id: "l2",
            routeIndex: routeIndex,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 1,
            departure: Date(),
            arrival: Date().addingTimeInterval(600),
            minutes: 10,
            stopCount: 1,
            routeShortName: "L2",
            headsign: "Campi Flegrei",
            mode: .metro,
            coordinates: []
        )
        let journey = TransitJourney(
            id: "l2-only",
            legs: [leg],
            departure: Date(),
            arrival: Date().addingTimeInterval(600),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        XCTAssertFalse(LiveCapability.supports(journey, store: store))
    }

    func testEveryRideModeSupportsATripActivity() throws {
        let modes: [TransitMode] = [.bus, .trolleybus, .metro, .rail, .tram, .funicular]
        for (index, mode) in modes.enumerated() {
            let leg = TransitJourneyLeg.ride(
                id: "activity-\(index)",
                routeIndex: 0,
                direction: 0,
                boardingStopIndex: 0,
                alightingStopIndex: 1,
                departure: Date(),
                arrival: Date().addingTimeInterval(600),
                minutes: 10,
                stopCount: 1,
                routeShortName: "T",
                headsign: "Test",
                mode: mode,
                coordinates: []
            )
            XCTAssertTrue(
                LiveCapability.supportsTripActivity(leg),
                "\(mode.rawValue) must support a followed trip"
            )
            let journey = TransitJourney(
                id: "activity-\(index)-journey",
                legs: [leg],
                departure: Date(),
                arrival: Date().addingTimeInterval(600),
                totalMinutes: 10,
                walkMinutes: 0,
                waitMinutes: 0,
                transferCount: 0,
                transfers: []
            )
            XCTAssertTrue(LiveCapability.supportsTripActivity(journey))
        }
    }

    func testWalkOnlyJourneyDoesNotSupportATripActivity() {
        let leg = TransitJourneyLeg.walk(
            id: "walk",
            from: CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25),
            to: CLLocationCoordinate2D(latitude: 40.85, longitude: 14.26),
            minutes: 5,
            title: "Walk"
        )
        let journey = TransitJourney(
            id: "walk-only",
            legs: [leg],
            departure: Date(),
            arrival: Date().addingTimeInterval(300),
            totalMinutes: 5,
            walkMinutes: 5,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        XCTAssertFalse(LiveCapability.supportsTripActivity(journey))
    }

    func testScheduledLine2SupportsAnActivityButIsNotLive() throws {
        let store = try bundledStore()
        let routeIndex = try XCTUnwrap(store.routes.firstIndex {
            $0.shortName.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("L2") == .orderedSame
        })
        let leg = TransitJourneyLeg.ride(
            id: "l2",
            routeIndex: routeIndex,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 1,
            departure: Date(),
            arrival: Date().addingTimeInterval(600),
            minutes: 10,
            stopCount: 1,
            routeShortName: "L2",
            headsign: "Campi Flegrei",
            mode: .metro,
            coordinates: []
        )
        let journey = TransitJourney(
            id: "l2-only",
            legs: [leg],
            departure: Date(),
            arrival: Date().addingTimeInterval(600),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        XCTAssertTrue(LiveCapability.supportsTripActivity(journey))
        XCTAssertFalse(LiveCapability.supports(journey, store: store))
    }

    func testAnmBusLegIsLiveInTheBundledFeed() throws {
        let store = try bundledStore()
        let routeIndex = try XCTUnwrap(store.routes.firstIndex { LiveCapability.supports($0) })
        XCTAssertTrue(LiveCapability.supports(routeIndex: routeIndex, store: store))
    }

    private func bundledStore() throws -> TransitStore {
        if let url = Bundle.main.url(forResource: "napoli_transit", withExtension: "json") {
            return try TransitStore(contentsOf: url)
        }
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/napoli_transit.json")
        return try TransitStore(contentsOf: url)
    }
}
