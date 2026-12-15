import XCTest
import CoreLocation
@testable import HowToGo

final class TripActivityTests: XCTestCase {
    private var fixtureStore: TransitStore!
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        fixtureStore = try TransitStore(contentsOf: url)
    }

    func testPhaseCoversWalkingWaitingOnBoardAndArrived() throws {
        let journey = try sampleJourney()

        XCTAssertEqual(TripActivityBuilder.phase(for: journey, at: base.addingTimeInterval(60)), .walking)
        XCTAssertEqual(TripActivityBuilder.phase(for: journey, at: base.addingTimeInterval(8 * 60)), .waiting)
        XCTAssertEqual(TripActivityBuilder.phase(for: journey, at: base.addingTimeInterval(12 * 60)), .onBoard)
        XCTAssertEqual(TripActivityBuilder.phase(for: journey, at: base.addingTimeInterval(21 * 60)), .walking)
        XCTAssertEqual(TripActivityBuilder.phase(for: journey, at: base.addingTimeInterval(25 * 60)), .arrived)
    }

    func testStateIncludesLineColourAndStopCount() throws {
        let journey = try sampleJourney()
        let ride = try XCTUnwrap(journey.rideLegs.first)

        let state = try XCTUnwrap(TripActivityBuilder.state(
            for: journey,
            ride: ride,
            store: fixtureStore,
            live: nil,
            stopsRemaining: 3,
            destinationName: "Destinazione",
            at: base.addingTimeInterval(12 * 60)
        ))

        XCTAssertEqual(state.phase, .onBoard)
        XCTAssertEqual(state.routeShortName, "R1")
        XCTAssertEqual(state.lineColorHex, "FFFFFF")
        XCTAssertEqual(state.stopsRemaining, 3)
        XCTAssertEqual(state.message, "Get off in 3 stops")
        XCTAssertEqual(state.boardingStopName, fixtureStore.stops[0].name)
        XCTAssertEqual(state.alightingStopName, fixtureStore.stops[4].name)
    }

    func testActivityIsOnlyCreatedForALiveAnmBus() throws {
        let fixtureJourney = try sampleJourney()
        XCTAssertNil(TripActivityBuilder.attributes(
            for: fixtureJourney,
            store: fixtureStore,
            originName: "Origin",
            destinationName: "Destination"
        ))

        let bundled = try bundledStore()
        let routeIndex = try XCTUnwrap(bundled.routes.firstIndex { LiveCapability.supports($0) })
        let route = bundled.routes[routeIndex]
        let ride = TransitJourneyLeg.ride(
            id: "live-bus",
            routeIndex: routeIndex,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 1,
            departure: base,
            arrival: base.addingTimeInterval(600),
            minutes: 10,
            stopCount: 1,
            routeShortName: route.shortName,
            headsign: route.longName,
            mode: .bus,
            coordinates: []
        )
        let journey = TransitJourney(
            id: "live-journey",
            legs: [ride],
            departure: base,
            arrival: base.addingTimeInterval(600),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        XCTAssertNotNil(TripActivityBuilder.attributes(
            for: journey,
            store: bundled,
            originName: "Origin",
            destinationName: "Destination"
        ))

        let metroIndex = try XCTUnwrap(bundled.routes.firstIndex {
            $0.shortName.caseInsensitiveCompare("L2") == .orderedSame
        })
        let metro = bundled.routes[metroIndex]
        let metroRide = TransitJourneyLeg.ride(
            id: "metro",
            routeIndex: metroIndex,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 1,
            departure: base,
            arrival: base.addingTimeInterval(600),
            minutes: 10,
            stopCount: 1,
            routeShortName: metro.shortName,
            headsign: metro.longName,
            mode: metro.mode,
            coordinates: []
        )
        let metroJourney = TransitJourney(
            id: "metro-journey",
            legs: [metroRide],
            departure: base,
            arrival: base.addingTimeInterval(600),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        XCTAssertNil(TripActivityBuilder.attributes(
            for: metroJourney,
            store: bundled,
            originName: "Origin",
            destinationName: "Destination"
        ))
    }

    func testStaleDateIsInTheFutureAndAfterArrival() throws {
        let journey = try sampleJourney()
        let now = base.addingTimeInterval(8 * 60)
        let stale = TripActivityBuilder.staleDate(for: journey, now: now)
        XCTAssertGreaterThan(stale, now)
        XCTAssertGreaterThanOrEqual(stale, journey.arrival)
    }

    func testForegroundNotificationPolicyShowsBannerAndSound() {
        XCTAssertTrue(NotificationDelegate.foregroundOptions.contains(.banner))
        XCTAssertTrue(NotificationDelegate.foregroundOptions.contains(.sound))
        XCTAssertTrue(NotificationDelegate.foregroundOptions.contains(.list))
    }

    private func sampleJourney() throws -> TransitJourney {
        let walkStart = TransitJourneyLeg.walk(
            id: "walk-1",
            from: fixtureStore.stops[0].coordinate,
            to: fixtureStore.stops[1].coordinate,
            minutes: 5,
            title: "Walk to stop"
        )
        let ride = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 4,
            departure: base.addingTimeInterval(10 * 60),
            arrival: base.addingTimeInterval(20 * 60),
            minutes: 10,
            stopCount: 4,
            routeShortName: "R1",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: [fixtureStore.stops[0].coordinate, fixtureStore.stops[4].coordinate]
        )
        let finalWalk = TransitJourneyLeg.walk(
            id: "walk-2",
            from: fixtureStore.stops[4].coordinate,
            to: fixtureStore.stops[7].coordinate,
            minutes: 4,
            title: "Walk to destination"
        )
        return TransitJourney(
            id: "phase-test",
            legs: [walkStart, ride, finalWalk],
            departure: base,
            arrival: base.addingTimeInterval(24 * 60),
            totalMinutes: 24,
            walkMinutes: 9,
            waitMinutes: 5,
            transferCount: 0,
            transfers: []
        )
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
