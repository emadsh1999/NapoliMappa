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

    // MARK: Every mode gets an activity

    func testActivityIsCreatedForBusAndScheduledMetro() throws {
        let bus = try sampleJourney()
        XCTAssertNotNil(TripActivityBuilder.attributes(
            for: bus,
            store: fixtureStore,
            originName: "Origin",
            destinationName: "Destination"
        ))

        let metro = try singleRideJourney(id: "metro-trip", mode: .metro)
        XCTAssertNotNil(TripActivityBuilder.attributes(
            for: metro,
            store: fixtureStore,
            originName: "Origin",
            destinationName: "Destination"
        ))

        let rail = try singleRideJourney(id: "rail-trip", mode: .rail)
        let tram = try singleRideJourney(id: "tram-trip", mode: .tram)
        let funicular = try singleRideJourney(id: "funicular-trip", mode: .funicular)
        for journey in [rail, tram, funicular] {
            XCTAssertNotNil(TripActivityBuilder.attributes(
                for: journey,
                store: fixtureStore,
                originName: "Origin",
                destinationName: "Destination"
            ), "a \(journey.rideLegs.first?.mode?.rawValue ?? "?") leg must have a Live Activity")
        }
    }

    func testWalkOnlyJourneyHasNoActivity() throws {
        let walk = TransitJourneyLeg.walk(
            id: "walk-only",
            from: fixtureStore.stops[0].coordinate,
            to: fixtureStore.stops[1].coordinate,
            minutes: 5,
            title: "Walk"
        )
        let journey = TransitJourney(
            id: "walk-only",
            legs: [walk],
            departure: base,
            arrival: base.addingTimeInterval(300),
            totalMinutes: 5,
            walkMinutes: 5,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        XCTAssertNil(TripActivityBuilder.attributes(
            for: journey,
            store: fixtureStore,
            originName: "Origin",
            destinationName: "Destination"
        ))
    }

    // MARK: State follows the current leg

    func testScheduledSecondLegIsMarkedScheduledWithLegNumbering() throws {
        let journey = try transferJourney()
        let progress = TripProgress(
            rideIndex: 1,
            phase: .onBoard,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: base.addingTimeInterval(25 * 60)
        )

        let state = try XCTUnwrap(TripActivityBuilder.state(
            for: journey,
            progress: progress,
            store: fixtureStore,
            live: nil,
            stopsRemaining: 2,
            destinationName: "Destinazione",
            at: base.addingTimeInterval(30 * 60)
        ))

        XCTAssertEqual(state.phase, .onBoard)
        XCTAssertEqual(state.legIndex, 2)
        XCTAssertEqual(state.legCount, 2)
        XCTAssertEqual(state.routeShortName, "R2")
        XCTAssertEqual(state.boardingStopName, fixtureStore.stops[2].name)
        XCTAssertEqual(state.alightingStopName, fixtureStore.stops[5].name)
        XCTAssertEqual(state.stopsRemaining, 2)
        XCTAssertFalse(state.isRealtime)
        XCTAssertTrue(state.isScheduled)
        XCTAssertNil(state.stopsAway)
        XCTAssertEqual(state.message, "Get off in 2 stops")
        XCTAssertEqual(state.departure, base.addingTimeInterval(25 * 60))
        XCTAssertEqual(state.arrival, base.addingTimeInterval(35 * 60))
    }

    func testWalkingPhaseUsesWalkMinutesBeforeTheCurrentLeg() throws {
        let journey = try sampleJourney()
        let progress = TripProgress(
            rideIndex: 0,
            phase: .walkingToStop,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: base.addingTimeInterval(5 * 60)
        )

        let state = try XCTUnwrap(TripActivityBuilder.state(
            for: journey,
            progress: progress,
            store: fixtureStore,
            live: nil,
            stopsRemaining: nil,
            destinationName: "Destinazione",
            at: base.addingTimeInterval(60)
        ))

        XCTAssertEqual(state.phase, .walkingToStop)
        XCTAssertEqual(state.legIndex, 1)
        XCTAssertEqual(state.legCount, 1)
        XCTAssertEqual(state.message, "Walk 5 min to \(fixtureStore.stops[0].name)")
        XCTAssertEqual(state.minutesToDeparture, 9)
    }

    func testTransferWalkPhaseSaysTransfer() throws {
        let journey = try transferJourney()
        let progress = TripProgress(
            rideIndex: 1,
            phase: .transferWalk,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: base.addingTimeInterval(23 * 60)
        )
        let state = try XCTUnwrap(TripActivityBuilder.state(
            for: journey,
            progress: progress,
            store: fixtureStore,
            live: nil,
            stopsRemaining: nil,
            destinationName: "Destinazione",
            at: base.addingTimeInterval(21 * 60)
        ))
        XCTAssertEqual(state.phase, .transferWalk)
        XCTAssertEqual(state.message, "Transfer: walk 3 min to \(fixtureStore.stops[2].name)")
    }

    func testLiveBusStateUsesMeasuredETAAndStopsAway() throws {
        let journey = try sampleJourney()
        let ride = try XCTUnwrap(journey.rideLegs.first)
        let progress = TripProgress(
            rideIndex: 0,
            phase: .waitingAtStop,
            nearBoardingStop: true,
            nearAlightingStop: false,
            rideDelay: 120,
            readyAt: base.addingTimeInterval(5 * 60)
        )
        let live = LiveBusArrival(
            id: "v1",
            vehicleID: "v1",
            vehicleLabel: "BUS 1",
            expected: ride.departure!.addingTimeInterval(120),
            minutes: 2,
            routeShortName: "R1",
            boardingStopName: fixtureStore.stops[0].name,
            isRealtime: true,
            stopsAway: 4,
            leaveInMinutes: 0
        )

        let state = try XCTUnwrap(TripActivityBuilder.state(
            for: journey,
            progress: progress,
            store: fixtureStore,
            live: live,
            stopsRemaining: nil,
            destinationName: "Destinazione",
            at: base.addingTimeInterval(9 * 60)
        ))

        XCTAssertTrue(state.isRealtime)
        XCTAssertFalse(state.isScheduled)
        XCTAssertEqual(state.stopsAway, 4)
        XCTAssertEqual(state.departure, ride.departure!.addingTimeInterval(120))
        XCTAssertEqual(state.message, "R1 in 2 min at \(fixtureStore.stops[0].name)")
        XCTAssertEqual(state.minutesToDeparture, 3)
    }

    func testArrivedStateCarriesDestinationMessage() throws {
        let journey = try sampleJourney()
        let progress = TripProgress(
            rideIndex: 0,
            phase: .arrived,
            nearBoardingStop: false,
            nearAlightingStop: true,
            rideDelay: 0,
            readyAt: journey.arrival
        )
        let state = try XCTUnwrap(TripActivityBuilder.state(
            for: journey,
            progress: progress,
            store: fixtureStore,
            live: nil,
            stopsRemaining: 0,
            destinationName: "Destinazione",
            at: journey.arrival
        ))
        XCTAssertEqual(state.phase, .arrived)
        XCTAssertEqual(state.message, "You have arrived at Destinazione")
        XCTAssertEqual(state.minutesToDeparture, 0)
    }

    func testEveryTripPhaseHasATitleAndSymbol() {
        for phase in TripPhase.allCases {
            XCTAssertFalse(phase.title.isEmpty)
            XCTAssertFalse(phase.symbol.isEmpty)
        }
        XCTAssertEqual(TripPhase.allCases.count, 5)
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

    func testTripDeepLinkIsRecognised() {
        XCTAssertTrue(TripActivityLink.isTrip(TripActivityLink.url))
        XCTAssertTrue(TripActivityLink.isTrip(URL(string: "howtogo://trip")!))
        XCTAssertFalse(TripActivityLink.isTrip(URL(string: "howtogo://route?saved=a")!))
        XCTAssertFalse(TripActivityLink.isTrip(URL(string: "https://trip")!))
    }

    // MARK: Fixtures

    private func sampleJourney() throws -> TransitJourney {
        let walkStart = TransitJourneyLeg.walk(
            id: "walk-1",
            from: fixtureStore.stops[0].coordinate,
            to: fixtureStore.stops[0].coordinate,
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

    /// Two rides with a transfer walk between them, for leg-focus tests.
    private func transferJourney() throws -> TransitJourney {
        let access = TransitJourneyLeg.walk(
            id: "walk-access",
            from: fixtureStore.stops[0].coordinate,
            to: fixtureStore.stops[0].coordinate,
            minutes: 5,
            title: "Walk to stop"
        )
        let first = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 2,
            departure: base.addingTimeInterval(10 * 60),
            arrival: base.addingTimeInterval(20 * 60),
            minutes: 10,
            stopCount: 2,
            routeShortName: "R1",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: []
        )
        let transfer = TransitJourneyLeg.walk(
            id: "walk-transfer",
            from: fixtureStore.stops[2].coordinate,
            to: fixtureStore.stops[2].coordinate,
            minutes: 3,
            title: "Transfer"
        )
        let second = TransitJourneyLeg.ride(
            id: "ride-2",
            routeIndex: 1,
            direction: 0,
            boardingStopIndex: 2,
            alightingStopIndex: 5,
            departure: base.addingTimeInterval(25 * 60),
            arrival: base.addingTimeInterval(35 * 60),
            minutes: 10,
            stopCount: 3,
            routeShortName: "R2",
            headsign: "Destinazione",
            mode: .metro,
            coordinates: []
        )
        let egress = TransitJourneyLeg.walk(
            id: "walk-egress",
            from: fixtureStore.stops[5].coordinate,
            to: fixtureStore.stops[7].coordinate,
            minutes: 4,
            title: "Walk to destination"
        )
        return TransitJourney(
            id: "transfer-test",
            legs: [access, first, transfer, second, egress],
            departure: base,
            arrival: base.addingTimeInterval(39 * 60),
            totalMinutes: 39,
            walkMinutes: 12,
            waitMinutes: 5,
            transferCount: 1,
            transfers: []
        )
    }

    private func singleRideJourney(id: String, mode: TransitMode) throws -> TransitJourney {
        let ride = TransitJourneyLeg.ride(
            id: "\(id)-ride",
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
            mode: mode,
            coordinates: []
        )
        return TransitJourney(
            id: id,
            legs: [ride],
            departure: base.addingTimeInterval(10 * 60),
            arrival: base.addingTimeInterval(20 * 60),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
    }
}
