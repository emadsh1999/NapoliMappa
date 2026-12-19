import XCTest
import CoreLocation
@testable import HowToGo

/// Step 3 pure navigation state-machine tests. Every transition is driven by
/// real location and the followed vehicle (or the timetable when no live
/// vehicle exists), never by the clock alone for a live trip.
final class TripNavigatorTests: XCTestCase {
    private var store: TransitStore!
    /// 07:50 in Rome on the fixture's service day. The fixture's R1 trip
    /// departs Corso A at 08:00 and reaches Incrocio B at 08:10.
    private let base = Date(timeIntervalSince1970: 1_797_240_000 - 150 * 60)

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
    }

    // MARK: Fixtures

    private func oneRideJourney(
        accessMinutes: Int = 5,
        egressMinutes: Int? = nil,
        id: String = "nav-one-ride"
    ) -> TransitJourney {
        let origin = store.stops[0].coordinate
        let access = TransitJourneyLeg.walk(
            id: "walk-access",
            from: origin,
            to: store.stops[1].coordinate,
            minutes: accessMinutes,
            title: "Walk to stop"
        )
        let ride = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 3,
            departure: base.addingTimeInterval(10 * 60),
            arrival: base.addingTimeInterval(20 * 60),
            minutes: 10,
            stopCount: 2,
            routeShortName: "R1",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: []
        )
        var legs: [TransitJourneyLeg] = [access, ride]
        var arrival = base.addingTimeInterval(20 * 60)
        if let egressMinutes {
            let egress = TransitJourneyLeg.walk(
                id: "walk-egress",
                from: store.stops[3].coordinate,
                to: store.stops[7].coordinate,
                minutes: egressMinutes,
                title: "Walk to destination"
            )
            legs.append(egress)
            arrival = arrival.addingTimeInterval(TimeInterval(egressMinutes * 60))
        }
        return TransitJourney(
            id: id,
            legs: legs,
            departure: base,
            arrival: arrival,
            totalMinutes: Int(arrival.timeIntervalSince(base) / 60),
            walkMinutes: accessMinutes + (egressMinutes ?? 0),
            waitMinutes: 5,
            transferCount: 0,
            transfers: []
        )
    }

    private func twoRideJourney() -> TransitJourney {
        let access = TransitJourneyLeg.walk(
            id: "walk-access",
            from: store.stops[0].coordinate,
            to: store.stops[1].coordinate,
            minutes: 5,
            title: "Walk to stop"
        )
        let first = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 3,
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
            from: store.stops[3].coordinate,
            to: store.stops[3].coordinate,
            minutes: 3,
            title: "Transfer"
        )
        let second = TransitJourneyLeg.ride(
            id: "ride-2",
            routeIndex: 1,
            direction: 0,
            boardingStopIndex: 3,
            alightingStopIndex: 5,
            departure: base.addingTimeInterval(25 * 60),
            arrival: base.addingTimeInterval(35 * 60),
            minutes: 10,
            stopCount: 2,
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
            id: "nav-two-ride",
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

    private func snapshot(
        sequence: Int?,
        coordinate: CLLocationCoordinate2D,
        routeIndex: Int = 0,
        tripStore: TransitStore? = nil
    ) -> TripVehicleSnapshot {
        let trip = (tripStore ?? store).trips(routeIndex: routeIndex, direction: 0).first
        return TripVehicleSnapshot(
            id: "live-test",
            coordinate: coordinate,
            trip: trip,
            currentStopSequence: sequence,
            isRealtime: true
        )
    }

    private func advance(
        _ previous: TripNavigator?,
        journey: TransitJourney,
        at seconds: TimeInterval,
        location: CLLocationCoordinate2D? = nil,
        vehicle: TripVehicleSnapshot? = nil,
        walkingRoutes: [String: WalkingRoute] = [:],
        destinationName: String = "Destinazione",
        store override: TransitStore? = nil
    ) throws -> TripNavigatorResult {
        try XCTUnwrap(TripNavigator.advance(
            previous: previous,
            journey: journey,
            store: override ?? store,
            now: base.addingTimeInterval(seconds),
            location: location,
            liveETA: [:],
            vehicle: vehicle,
            walkingRoutes: walkingRoutes,
            destinationName: destinationName
        ))
    }

    // MARK: Walking → waiting

    func testClockAloneNeverLeavesWalkingAndGPSAtTheStopDoes() throws {
        let journey = oneRideJourney()
        let origin = store.stops[0].coordinate
        let stop = store.stops[1].coordinate

        let start = try advance(nil, journey: journey, at: 0, location: origin)
        XCTAssertEqual(start.state.phase, .walkingToStop)
        XCTAssertEqual(start.state.rideIndex, 0)
        XCTAssertEqual(start.instruction.primary, "Walk 5 min to Corso A")
        XCTAssertEqual(start.instruction.next, "Board line R1 at Corso A, 08:00 (10 min)")

        // Ten minutes pass while the rider is still at the origin: the clock
        // does not fake arrival at the stop or boarding.
        let stillWalking = try advance(nil, journey: journey, at: 10 * 60, location: origin)
        XCTAssertEqual(stillWalking.state.phase, .walkingToStop)
        XCTAssertFalse(stillWalking.events.contains(.reachedStop))

        // GPS at the boarding stop latches the rider at the stop.
        let arrivedAtStop = try advance(nil, journey: journey, at: 2 * 60, location: stop)
        XCTAssertEqual(arrivedAtStop.state.phase, .waitingAtStop)
        XCTAssertTrue(arrivedAtStop.events.contains(.reachedStop))
        XCTAssertEqual(arrivedAtStop.instruction.primary, "Board line R1 at Corso A, 08:00 (8 min)")
        XCTAssertEqual(arrivedAtStop.instruction.next, "Stay on for 2 stops")

        // GPS jitter inside the 64 m exit radius keeps the latch; the phase
        // stays waiting at the stop.
        let offset = CLLocationCoordinate2D(latitude: stop.latitude + 0.0005, longitude: stop.longitude)
        let jitter = try advance(arrivedAtStop.state, journey: journey, at: 2.5 * 60, location: offset)
        XCTAssertEqual(jitter.state.phase, .waitingAtStop)
        XCTAssertTrue(jitter.state.nearBoardingStop)
    }

    // MARK: Live vehicle boarding, next-stop alert and alighting

    func testLiveVehicleDrivesBoardingNextStopAlertAndArrival() throws {
        let journey = oneRideJourney()
        let stop1 = store.stops[1].coordinate
        let stop2 = store.stops[2].coordinate
        let stop3 = store.stops[3].coordinate

        let waiting = try advance(nil, journey: journey, at: 1 * 60, location: stop1)
        XCTAssertEqual(waiting.state.phase, .waitingAtStop)

        // A vehicle that is not at the stop yet does not board the rider even
        // when the timetable says it is time.
        let timeOnly = try advance(
            waiting.state,
            journey: journey,
            at: 10 * 60,
            location: stop1,
            vehicle: snapshot(sequence: nil, coordinate: stop2, tripStore: store)
        )
        XCTAssertEqual(timeOnly.state.phase, .waitingAtStop)

        let boarded = try advance(
            waiting.state,
            journey: journey,
            at: 10 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 1, coordinate: stop1, tripStore: store)
        )
        XCTAssertEqual(boarded.state.phase, .onBoard)
        XCTAssertEqual(boarded.events, [.boarded])
        XCTAssertEqual(boarded.state.stopsRemaining, 2)
        XCTAssertEqual(boarded.instruction.primary, "Stay on for 2 stops")
        XCTAssertEqual(boarded.instruction.next, "Get off at Incrocio B")

        // Vehicle moves to the next stop: one stop remains, one alert is sent.
        let nextStop = try advance(
            boarded.state,
            journey: journey,
            at: 12 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 2, coordinate: stop2, tripStore: store)
        )
        XCTAssertEqual(nextStop.state.phase, .onBoard)
        XCTAssertEqual(nextStop.state.stopsRemaining, 1)
        XCTAssertTrue(nextStop.events.contains(.getOffAtNextStop))
        XCTAssertEqual(nextStop.instruction.primary, "Get off at the next stop")
        XCTAssertEqual(nextStop.instruction.next, "Get off at Incrocio B")

        // Repeating the tick at the same vehicle position does not re-alert.
        let repeatTick = try advance(
            nextStop.state,
            journey: journey,
            at: 12 * 60 + 15,
            location: stop1,
            vehicle: snapshot(sequence: 2, coordinate: stop2, tripStore: store)
        )
        XCTAssertFalse(repeatTick.events.contains(.getOffAtNextStop))

        // Vehicle reaches the alighting stop: rider alights, no egress walk so
        // the trip is arrived.
        let arrived = try advance(
            nextStop.state,
            journey: journey,
            at: 20 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 3, coordinate: stop3, tripStore: store)
        )
        XCTAssertEqual(arrived.state.phase, .arrived)
        XCTAssertEqual(arrived.events, [.alighted(rideIndex: 0), .arrived])
        XCTAssertTrue(arrived.state.hasArrived)
        XCTAssertEqual(arrived.instruction.primary, "You have arrived")
        XCTAssertEqual(arrived.instruction.next, "at Destinazione")
        XCTAssertEqual(arrived.progressSnapshot.phase, .arrived)
        XCTAssertEqual(arrived.state.progressSnapshot.phase, .arrived)
    }

    func testScheduledFallbackBoardsOnlyAfterDepartureAtTheStop() throws {
        let journey = oneRideJourney()
        let stop1 = store.stops[1].coordinate
        let waiting = try advance(nil, journey: journey, at: 1 * 60, location: stop1)

        let beforeDeparture = try advance(waiting.state, journey: journey, at: 9 * 60, location: stop1)
        XCTAssertEqual(beforeDeparture.state.phase, .waitingAtStop)

        let afterDeparture = try advance(waiting.state, journey: journey, at: 10 * 60, location: stop1)
        XCTAssertEqual(afterDeparture.state.phase, .onBoard)
        XCTAssertTrue(afterDeparture.events.contains(.boarded))
    }

    // MARK: Missed bus

    func testVehicleLeavingWithoutRiderOffersNextDeparture() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("howtogo-trip-navigator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let fixtureURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any]
        )
        var trips = try XCTUnwrap(json["trips"] as? [[Any]])
        // A later run of R1, one hour after the missed one.
        trips.append([0, 0, 0, 0, 1, [[1, 32_400, 0], [2, 32_700, 1], [3, 33_000, 2]], "TEST:R1-late"])
        json["trips"] = trips
        let laterURL = directory.appendingPathComponent("transit.json")
        try JSONSerialization.data(withJSONObject: json).write(to: laterURL)
        let laterStore = try TransitStore(contentsOf: laterURL)

        let journey = oneRideJourney()
        let stop1 = store.stops[1].coordinate
        let stop2 = store.stops[2].coordinate
        let waiting = try advance(nil, journey: journey, at: 1 * 60, location: stop1, store: laterStore)

        // Vehicle is at Corso A (sequence 1) then leaves for Piazza A
        // (sequence 2) while the rider did not board.
        let missed = try advance(
            waiting.state,
            journey: journey,
            at: 2 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 2, coordinate: stop2, tripStore: laterStore),
            store: laterStore
        )
        XCTAssertEqual(missed.state.phase, .waitingAtStop)
        XCTAssertTrue(missed.events.contains(.missedBus))
        let offer = try XCTUnwrap(missed.state.missedBus)
        XCTAssertEqual(offer.rideLegID, "ride-1")
        XCTAssertEqual(offer.routeShortName, "R1")
        XCTAssertEqual(offer.boardingStopName, "Corso A")
        XCTAssertEqual(offer.nextDeparture, base.addingTimeInterval(70 * 60))
        XCTAssertEqual(offer.minutesUntilNext, 68)
        XCTAssertEqual(missed.instruction.primary, "You missed R1 at Corso A")
        XCTAssertEqual(missed.instruction.next, "Next departure at 09:00 (68 min)")

        // Without a later run, the same state offers no more departures today.
        let noLater = try advance(
            try advance(nil, journey: journey, at: 1 * 60, location: stop1).state,
            journey: journey,
            at: 2 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 2, coordinate: stop2, tripStore: store)
        )
        XCTAssertEqual(noLater.instruction.primary, "You missed R1 at Corso A")
        XCTAssertEqual(noLater.instruction.next, "No more departures today")
        XCTAssertNil(noLater.state.missedBus?.nextDeparture)
    }

    // MARK: Off-route walking with real turn-by-turn instructions

    func testRealWalkingRouteGivesStepsProgressOffRouteAndBackOnRoute() throws {
        let journey = oneRideJourney()
        let start = CLLocationCoordinate2D(latitude: 40.8300, longitude: 14.2400)
        let middle = CLLocationCoordinate2D(latitude: 40.8300, longitude: 14.2416)
        let end = CLLocationCoordinate2D(latitude: 40.8300, longitude: 14.2430)
        let path = [start, middle, end]
        let steps = [
            WalkingStep(instruction: "Turn right onto Via Test", distanceMeters: 126),
            WalkingStep(instruction: "Turn left toward Corso A", distanceMeters: 126)
        ]
        let route = WalkingRoute(
            coordinates: path,
            distanceMeters: 252,
            minutes: 3,
            isApproximate: false,
            steps: steps
        )
        let routes = ["walk-access": route]

        let walking = try advance(nil, journey: journey, at: 0, location: start, walkingRoutes: routes)
        XCTAssertEqual(walking.state.phase, .walkingToStop)
        XCTAssertEqual(walking.state.walkLegID, "walk-access")
        XCTAssertTrue(walking.instruction.turnHint?.hasPrefix("Turn right onto Via Test · in 12") == true)
        XCTAssertEqual(walking.instruction.symbol, "figure.walk")
        XCTAssertEqual(walking.state.walkProgressMeters, 0, accuracy: 1)

        let halfway = try advance(
            walking.state,
            journey: journey,
            at: 30,
            location: middle,
            walkingRoutes: routes
        )
        let total = TripNavigator.polylineLength(path)
        let expectedAlong = total * (0.0016 / 0.0030)
        XCTAssertEqual(halfway.state.walkProgressMeters, expectedAlong, accuracy: 12)
        XCTAssertGreaterThan(halfway.instruction.progress, 0)
        XCTAssertTrue(halfway.instruction.turnHint?.hasPrefix("Turn left toward Corso A") == true)
        XCTAssertFalse(halfway.state.isOffRoute)

        // Walk ~100 m north of the route: flagged off-route once.
        let off = CLLocationCoordinate2D(latitude: middle.latitude + 0.0009, longitude: middle.longitude)
        let offRoute = try advance(
            halfway.state,
            journey: journey,
            at: 45,
            location: off,
            walkingRoutes: routes
        )
        XCTAssertTrue(offRoute.state.isOffRoute)
        XCTAssertEqual(offRoute.events, [.offRoute])
        XCTAssertTrue(offRoute.instruction.isOffRoute)

        // Staying off-route does not repeat the event.
        let stillOff = try advance(
            offRoute.state,
            journey: journey,
            at: 60,
            location: off,
            walkingRoutes: routes
        )
        XCTAssertFalse(stillOff.events.contains(.offRoute))

        // Back within 30 m of the route clears the flag with one event.
        let back = CLLocationCoordinate2D(latitude: middle.latitude + 0.0001, longitude: middle.longitude)
        let backOn = try advance(
            stillOff.state,
            journey: journey,
            at: 75,
            location: back,
            walkingRoutes: routes
        )
        XCTAssertFalse(backOn.state.isOffRoute)
        XCTAssertTrue(backOn.events.contains(.backOnRoute))
    }

    // MARK: Final walk and terminal arrival

    func testFinalWalkRunsToDestinationAndArrivalIsTerminal() throws {
        let journey = oneRideJourney(egressMinutes: 4)
        let stop1 = store.stops[1].coordinate
        let stop3 = store.stops[3].coordinate
        let destination = store.stops[7].coordinate

        let waiting = try advance(nil, journey: journey, at: 1 * 60, location: stop1)
        let boarded = try advance(
            waiting.state,
            journey: journey,
            at: 10 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 1, coordinate: stop1)
        )
        let alighted = try advance(
            boarded.state,
            journey: journey,
            at: 20 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 3, coordinate: stop3)
        )
        XCTAssertEqual(alighted.state.phase, .finalWalk)
        XCTAssertEqual(alighted.events, [.alighted(rideIndex: 0)])
        XCTAssertEqual(alighted.instruction.primary, "Walk 4 min to Destinazione")
        XCTAssertEqual(alighted.instruction.next, "You have arrived")
        XCTAssertEqual(alighted.instruction.symbol, "figure.walk")
        XCTAssertEqual(alighted.state.progressSnapshot.phase, .finalWalk)

        // A location far from the destination does not finish the trip.
        let notYet = try advance(alighted.state, journey: journey, at: 21 * 60, location: stop3)
        XCTAssertEqual(notYet.state.phase, .finalWalk)

        let arrived = try advance(notYet.state, journey: journey, at: 24 * 60, location: destination)
        XCTAssertEqual(arrived.state.phase, .arrived)
        XCTAssertEqual(arrived.events, [.arrived])
        XCTAssertEqual(arrived.state.arrivedAt, base.addingTimeInterval(24 * 60))
        XCTAssertEqual(arrived.instruction.primary, "You have arrived")

        // Arrived is terminal: later ticks keep the arrival timestamp and emit
        // no further events even with contradictory GPS.
        let later = try advance(arrived.state, journey: journey, at: 60 * 60, location: stop1)
        XCTAssertEqual(later.state, arrived.state)
        XCTAssertTrue(later.events.isEmpty)
        XCTAssertEqual(later.instruction.primary, "You have arrived")
    }

    // MARK: Transfer and next-leg instruction

    func testTwoRideJourneyTransfersToSecondLegWithWalksIncluded() throws {
        let journey = twoRideJourney()
        let stop1 = store.stops[1].coordinate
        let stop3 = store.stops[3].coordinate
        let stop5 = store.stops[5].coordinate

        let waiting = try advance(nil, journey: journey, at: 1 * 60, location: stop1)
        XCTAssertEqual(waiting.instruction.next, "Stay on for 2 stops, then walk 3 min to Incrocio B")
        let boarded = try advance(
            waiting.state,
            journey: journey,
            at: 10 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 1, coordinate: stop1, routeIndex: 0)
        )
        XCTAssertEqual(boarded.state.phase, .onBoard)
        XCTAssertEqual(
            boarded.instruction.next,
            "Get off at Incrocio B, then board line R2 at Incrocio B"
        )

        let transfer = try advance(
            boarded.state,
            journey: journey,
            at: 20 * 60,
            location: stop1,
            vehicle: snapshot(sequence: 3, coordinate: stop3, routeIndex: 0)
        )
        XCTAssertEqual(transfer.state.phase, .transferWalk)
        XCTAssertEqual(transfer.state.rideIndex, 1)
        XCTAssertEqual(transfer.events, [.alighted(rideIndex: 0)])
        XCTAssertEqual(transfer.instruction.primary, "Transfer: walk 3 min to Incrocio B")

        let gotToTransferStop = try advance(
            transfer.state,
            journey: journey,
            at: 21 * 60,
            location: stop3
        )
        XCTAssertEqual(gotToTransferStop.state.phase, .waitingAtStop)
        XCTAssertEqual(gotToTransferStop.instruction.primary, "Board line R2 at Incrocio B, 08:15 (4 min)")

        // Vehicle on R2 arrives at the transfer stop and the rider boards.
        let boardedSecond = try advance(
            gotToTransferStop.state,
            journey: journey,
            at: 25 * 60,
            location: stop3,
            vehicle: snapshot(sequence: 1, coordinate: stop3, routeIndex: 1)
        )
        XCTAssertEqual(boardedSecond.state.phase, .onBoard)
        XCTAssertEqual(boardedSecond.state.rideIndex, 1)

        // Alighting from the last ride starts the final walk to the destination.
        let finalWalk = try advance(
            boardedSecond.state,
            journey: journey,
            at: 35 * 60,
            location: stop3,
            vehicle: snapshot(sequence: 3, coordinate: stop5, routeIndex: 1)
        )
        XCTAssertEqual(finalWalk.state.phase, .finalWalk)
        XCTAssertEqual(finalWalk.instruction.primary, "Walk 4 min to Destinazione")
    }

    // MARK: replacingRide

    func testReplacingRideOffsetsLaterLegsAndArrival() {
        let journey = twoRideJourney()
        let originalFirst = journey.legs[1]
        let replacement = TransitJourneyLeg.ride(
            id: originalFirst.id,
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 3,
            departure: base.addingTimeInterval(20 * 60),
            arrival: base.addingTimeInterval(30 * 60),
            minutes: 10,
            stopCount: 2,
            routeShortName: "R1",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: []
        )
        let updated = journey.replacingRide(at: 1, with: replacement)

        XCTAssertEqual(updated.legs[0].departure, journey.legs[0].departure, "access walk stays fixed")
        XCTAssertEqual(updated.legs[1].departure, base.addingTimeInterval(20 * 60))
        XCTAssertEqual(updated.legs[2].departure, journey.legs[2].departure?.addingTimeInterval(10 * 60))
        XCTAssertEqual(updated.legs[3].departure, journey.legs[3].departure?.addingTimeInterval(10 * 60))
        XCTAssertEqual(updated.arrival, journey.arrival.addingTimeInterval(10 * 60))
        XCTAssertEqual(updated.totalMinutes, journey.totalMinutes + 10)
        XCTAssertEqual(updated.waitMinutes, journey.waitMinutes + 10)
        XCTAssertEqual(updated.id, journey.id)

        // Out-of-range index is a no-op.
        let unchanged = journey.replacingRide(at: 99, with: replacement)
        XCTAssertEqual(unchanged.legs.count, journey.legs.count)
        XCTAssertEqual(unchanged.arrival, journey.arrival)
        XCTAssertEqual(unchanged.legs[1].departure, journey.legs[1].departure)
    }
}
