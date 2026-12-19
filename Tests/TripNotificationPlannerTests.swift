import XCTest
import CoreLocation
@testable import HowToGo

final class TripNotificationPlannerTests: XCTestCase {
    private var store: TransitStore!
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
    }

    func testOneReminderForEveryUpcomingLeg() throws {
        let journey = try transferJourney()
        let progress = TripProgress(
            rideIndex: 0,
            phase: .walkingToStop,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: base.addingTimeInterval(5 * 60)
        )

        let plans = TripNotificationPlanner.plans(
            for: journey,
            progress: progress,
            store: store,
            now: base
        )

        XCTAssertEqual(plans.count, 2)
        XCTAssertEqual(plans.map(\.legIndex), [0, 1])
        XCTAssertEqual(plans.map(\.legCount), [2, 2])
        XCTAssertEqual(plans.map(\.identifier), [
            TripNotificationPlanner.identifier(for: "ride-1"),
            TripNotificationPlanner.identifier(for: "ride-2"),
        ])
        XCTAssertTrue(plans.allSatisfy {
            $0.identifier.hasPrefix(TripNotificationPlanner.identifierPrefix)
        })
        XCTAssertEqual(plans[0].title, "Time to leave")
        XCTAssertTrue(plans[0].body.hasPrefix("Walk 5 min to Origin for R1 at "))
        XCTAssertTrue(plans[0].body.hasSuffix(" (scheduled)."))
        XCTAssertEqual(plans[1].title, "Next leg: R2")
        XCTAssertTrue(plans[1].body.hasPrefix("Leg 2 of 2: board R2 at Piazza A at "))
        XCTAssertTrue(plans[1].body.hasSuffix(" (scheduled)."))
        XCTAssertFalse(plans[0].isRealtime)
        XCTAssertFalse(plans[1].isRealtime)
    }

    func testBoardedLegIsNotRemindedAgain() throws {
        let journey = try transferJourney()
        let progress = TripProgress(
            rideIndex: 0,
            phase: .onBoard,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: base.addingTimeInterval(10 * 60)
        )

        let plans = TripNotificationPlanner.plans(
            for: journey,
            progress: progress,
            store: store,
            now: base.addingTimeInterval(10 * 60)
        )

        XCTAssertEqual(plans.map(\.legID), ["ride-2"])
        XCTAssertEqual(plans[0].title, "Next leg: R2")
    }

    func testArrivedTripCancelsAllReminders() throws {
        let journey = try transferJourney()
        let progress = TripProgress(
            rideIndex: 1,
            phase: .arrived,
            nearBoardingStop: false,
            nearAlightingStop: true,
            rideDelay: 0,
            readyAt: journey.arrival
        )

        XCTAssertTrue(TripNotificationPlanner.plans(
            for: journey,
            progress: progress,
            store: store,
            now: journey.arrival
        ).isEmpty)
    }

    func testWaitingAtStopRemindsImmediatelyWithoutPretendingLiveData() throws {
        let journey = try transferJourney()
        let progress = TripProgress(
            rideIndex: 0,
            phase: .waitingAtStop,
            nearBoardingStop: true,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: base.addingTimeInterval(5 * 60)
        )

        let plans = TripNotificationPlanner.plans(
            for: journey,
            progress: progress,
            store: store,
            now: base.addingTimeInterval(8 * 60)
        )

        XCTAssertEqual(plans[0].title, "R1 arriving")
        XCTAssertTrue(plans[0].body.hasPrefix("R1 is scheduled at Origin at "))
        XCTAssertTrue(plans[0].body.hasSuffix("."))
        XCTAssertLessThanOrEqual(
            plans[0].fireDate.timeIntervalSince(base.addingTimeInterval(8 * 60)),
            10
        )
        XCTAssertFalse(plans[0].isRealtime)
    }

    func testLiveBusUsesMeasuredETAAndSaysLive() throws {
        let journey = try transferJourney()
        let progress = TripProgress(
            rideIndex: 0,
            phase: .walkingToStop,
            nearBoardingStop: false,
            nearAlightingStop: false,
            rideDelay: 0,
            readyAt: base.addingTimeInterval(5 * 60)
        )
        let expected = base.addingTimeInterval(14 * 60)
        let live = LiveBusArrival(
            id: "v1",
            vehicleID: "v1",
            vehicleLabel: "BUS 1",
            expected: expected,
            minutes: 6,
            routeShortName: "R1",
            boardingStopName: "Origin",
            isRealtime: true,
            stopsAway: 3,
            leaveInMinutes: 1
        )

        let plans = TripNotificationPlanner.plans(
            for: journey,
            progress: progress,
            store: store,
            liveETA: ["ride-1": live],
            now: base
        )

        XCTAssertTrue(plans[0].isRealtime)
        XCTAssertTrue(plans[0].body.hasPrefix("Walk 5 min to Origin for R1 at "))
        XCTAssertFalse(plans[0].body.contains("scheduled"))
        XCTAssertEqual(
            plans[0].fireDate,
            expected.addingTimeInterval(-5 * 60)
        )
        XCTAssertFalse(plans[1].isRealtime)
    }

    // MARK: Fixture

    private func transferJourney() throws -> TransitJourney {
        let access = TransitJourneyLeg.walk(
            id: "walk-access",
            from: store.stops[0].coordinate,
            to: store.stops[0].coordinate,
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
            from: store.stops[2].coordinate,
            to: store.stops[2].coordinate,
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
            from: store.stops[5].coordinate,
            to: store.stops[7].coordinate,
            minutes: 4,
            title: "Walk to destination"
        )
        return TransitJourney(
            id: "notification-test",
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

    // MARK: Navigation event plans (Step 3)

    func testEventPlansAreQuietSingleAlertsWithStableIdentifiers() throws {
        let journey = try transferJourney()
        var state = try XCTUnwrap(TripNavigator.advance(
            previous: nil,
            journey: journey,
            store: store,
            now: base,
            location: nil
        )).state

        // Waiting at the stop.
        state.phase = .waitingAtStop
        let waiting = TripNotificationPlanner.eventPlans(
            for: journey,
            state: state,
            store: store,
            destinationName: "Destinazione",
            now: base.addingTimeInterval(120)
        )
        XCTAssertEqual(waiting.count, 1)
        XCTAssertEqual(waiting[0].identifier, "howtogo.event.notification-test.at-stop-0")
        XCTAssertEqual(waiting[0].kind, .navigationEvent)
        XCTAssertEqual(waiting[0].title, "You're at Origin")
        XCTAssertTrue(waiting[0].body.hasPrefix("R1 leaves at "))
        XCTAssertEqual(waiting[0].fireDate, base.addingTimeInterval(122))
        XCTAssertFalse(waiting[0].isRealtime)
        XCTAssertEqual(waiting[0].interruption, .active)
        XCTAssertFalse(waiting[0].playsSound)
        XCTAssertEqual(waiting[0].legIndex, 0)
        XCTAssertEqual(waiting[0].legCount, 2)

        // Missed bus with no later run.
        state.missedBus = MissedBusOffer(
            rideLegID: "ride-1",
            routeShortName: "R1",
            boardingStopName: "Origin",
            missedDeparture: base.addingTimeInterval(10 * 60),
            nextDeparture: nil,
            minutesUntilNext: nil,
            detectedAt: base.addingTimeInterval(120)
        )
        let missed = TripNotificationPlanner.eventPlans(
            for: journey,
            state: state,
            store: store,
            destinationName: "Destinazione",
            now: base.addingTimeInterval(120)
        )
        XCTAssertEqual(missed.map(\.identifier), ["howtogo.event.notification-test.missed-bus-ride-1"])
        XCTAssertEqual(missed[0].title, "You missed R1")
        XCTAssertEqual(missed[0].body, "No more departures today")
        XCTAssertFalse(missed[0].playsSound)

        // On board with the next-stop alert.
        state.missedBus = nil
        state.phase = .onBoard
        state.didAlertNextStop = true
        state.stopsRemaining = 1
        let onBoard = TripNotificationPlanner.eventPlans(
            for: journey,
            state: state,
            store: store,
            destinationName: "Destinazione",
            now: base.addingTimeInterval(180)
        )
        XCTAssertEqual(onBoard.map(\.identifier), [
            "howtogo.event.notification-test.on-board-0",
            "howtogo.event.notification-test.next-stop-0",
        ])
        XCTAssertEqual(onBoard[0].title, "On board R1")
        XCTAssertEqual(onBoard[0].body, "Get off at Piazza A")
        XCTAssertEqual(onBoard[1].title, "Get off at the next stop")
        XCTAssertEqual(onBoard[1].body, "Next stop: Piazza A")
        XCTAssertTrue(onBoard.allSatisfy { $0.kind == .navigationEvent && !$0.playsSound })

        // Off-route walking.
        state.phase = .walkingToStop
        state.isOffRoute = true
        state.walkLegID = "walk-access"
        let offRoute = TripNotificationPlanner.eventPlans(
            for: journey,
            state: state,
            store: store,
            destinationName: "Destinazione",
            now: base.addingTimeInterval(200)
        )
        XCTAssertEqual(offRoute.map(\.identifier), ["howtogo.event.notification-test.off-route-walk-access"])
        XCTAssertEqual(offRoute[0].title, "Off route")
        XCTAssertEqual(offRoute[0].body, "Finding a new walking route to Origin")

        // Arrived.
        state.isOffRoute = false
        state.phase = .arrived
        let arrived = TripNotificationPlanner.eventPlans(
            for: journey,
            state: state,
            store: store,
            destinationName: "Destinazione",
            now: base.addingTimeInterval(240)
        )
        XCTAssertEqual(arrived.map(\.identifier), ["howtogo.event.notification-test.arrived"])
        XCTAssertEqual(arrived[0].title, "You have arrived")
        XCTAssertEqual(arrived[0].body, "Arrived at Destinazione")
        XCTAssertFalse(arrived[0].playsSound)
        XCTAssertEqual(arrived[0].interruption, .active)
    }
}
