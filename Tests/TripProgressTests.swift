import XCTest
import CoreLocation
@testable import HowToGo

/// Step 2 model tests: a two-ride journey walks through every phase, GPS
/// jitter cannot move progress backwards, proximity thresholds use hysteresis,
/// and a late live bus keeps the rider waiting (and delays the arrival).
final class TripProgressTests: XCTestCase {
    private var store: TransitStore!
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
    }

    // MARK: Two-ride journey covers every phase

    func testTwoRideJourneyVisitsEveryPhaseInOrderAndAdvancesToLegTwo() throws {
        let journey = makeTwoRideJourney()
        XCTAssertEqual(journey.rideLegs.count, 2)

        var progress: TripProgress?
        var transitions: [(phase: TripProgressPhase, rideIndex: Int)] = []

        // Tick every 15 s across the whole trip with no GPS fix, so the
        // schedule drives the first pass through all phases.
        var seconds = 0.0
        while seconds <= 39 * 60 {
            let next = try XCTUnwrap(TripProgress.advance(
                previous: progress,
                journey: journey,
                store: store,
                now: base.addingTimeInterval(seconds),
                location: nil
            ))
            if let last = transitions.last {
                if last.phase != next.phase || last.rideIndex != next.rideIndex {
                    transitions.append((next.phase, next.rideIndex))
                }
            } else {
                transitions.append((next.phase, next.rideIndex))
            }
            progress = next
            seconds += 15
        }

        XCTAssertEqual(transitions.map(\.phase), [
            .walkingToStop,
            .waitingAtStop,
            .onBoard,
            .transferWalk,
            .waitingAtStop,
            .onBoard,
            .arrived
        ])
        XCTAssertEqual(transitions.map(\.rideIndex), [0, 0, 0, 1, 1, 1, 1])

        // Pin the key instants so a changed threshold/timing is caught.
        XCTAssertEqual(try advance(previous: nil, journey: journey, at: 1 * 60).phase, .walkingToStop)
        XCTAssertEqual(try advance(previous: nil, journey: journey, at: 1 * 60).rideIndex, 0)
        XCTAssertEqual(try advance(previous: nil, journey: journey, at: 4 * 60 + 30).phase, .waitingAtStop)
        XCTAssertEqual(try advance(previous: nil, journey: journey, at: 8 * 60 + 30).phase, .onBoard)
        let transfer = try advance(previous: nil, journey: journey, at: 18 * 60 + 30)
        XCTAssertEqual(transfer.phase, .transferWalk)
        XCTAssertEqual(transfer.rideIndex, 1, "auto-advance to leg 2 after alighting")
        XCTAssertEqual(try advance(previous: nil, journey: journey, at: 21 * 60 + 30).phase, .waitingAtStop)
        let secondRide = try advance(previous: nil, journey: journey, at: 26 * 60 + 30)
        XCTAssertEqual(secondRide.phase, .onBoard)
        XCTAssertEqual(secondRide.rideIndex, 1)
        let arrived = try advance(previous: nil, journey: journey, at: 38 * 60 + 30)
        XCTAssertEqual(arrived.phase, .arrived)
        XCTAssertEqual(arrived.rideIndex, 1)
    }

    // MARK: GPS jitter, thresholds and hysteresis

    func testGPSJitterKeepsTheRiderWaitingAndNeverMovesBackwards() throws {
        let journey = makeTwoRideJourney()
        let boarding = store.stops[1].coordinate

        // 30 m from the stop -> latched as at-stop and moves to waiting early,
        // before the 4 min access walk would be over.
        let early = try XCTUnwrap(TripProgress.advance(
            previous: nil,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(30),
            location: offset(boarding, meters: 30)
        ))
        XCTAssertEqual(early.phase, .waitingAtStop)
        XCTAssertTrue(early.nearBoardingStop)

        // Jitter to 55 m: inside the hysteresis exit radius (64 m), so the
        // latch stays set (even though the phase itself never regresses).
        let wobble = try XCTUnwrap(TripProgress.advance(
            previous: early,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(45),
            location: offset(boarding, meters: 55)
        ))
        XCTAssertTrue(wobble.nearBoardingStop)
        XCTAssertEqual(wobble.phase, .waitingAtStop)

        // Step outside the exit radius: latch clears, but the phase still never
        // moves back to walkingToStop.
        let outside = try XCTUnwrap(TripProgress.advance(
            previous: wobble,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(60),
            location: offset(boarding, meters: 70)
        ))
        XCTAssertFalse(outside.nearBoardingStop)
        XCTAssertEqual(outside.phase, .waitingAtStop)

        // Jitter near the boarding stop while already on board cannot send the
        // rider back to waiting/walking.
        let onBoard = try advance(previous: nil, journey: journey, at: 9 * 60, location: nil)
        XCTAssertEqual(onBoard.phase, .onBoard)
        let onBoardJitter = try XCTUnwrap(TripProgress.advance(
            previous: onBoard,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(9 * 60 + 20),
            location: boarding
        ))
        XCTAssertEqual(onBoardJitter.phase, .onBoard)
        XCTAssertEqual(onBoardJitter.rideIndex, 0)

        // Jitter near the old first-leg stops during the transfer must not
        // move the ride index back to leg 1.
        let transfer = try advance(previous: nil, journey: journey, at: 18 * 60 + 30, location: nil)
        XCTAssertEqual(transfer.phase, .transferWalk)
        XCTAssertEqual(transfer.rideIndex, 1)
        let transferJitter = try XCTUnwrap(TripProgress.advance(
            previous: transfer,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(18 * 60 + 40),
            location: store.stops[1].coordinate
        ))
        XCTAssertEqual(transferJitter.phase, .transferWalk)
        XCTAssertEqual(transferJitter.rideIndex, 1)

        // Arrived is terminal even if an old timestamp/location is fed back.
        let arrived = try advance(previous: nil, journey: journey, at: 39 * 60, location: nil)
        XCTAssertEqual(arrived.phase, .arrived)
        let terminal = try XCTUnwrap(TripProgress.advance(
            previous: arrived,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(2 * 60),
            location: store.stops[1].coordinate
        ))
        XCTAssertEqual(terminal.phase, .arrived)
        XCTAssertEqual(terminal.rideIndex, 1)
    }

    func testAlightingStopThresholdUsesEightyMetres() throws {
        let journey = makeTwoRideJourney()
        let onBoard = try advance(previous: nil, journey: journey, at: 9 * 60, location: nil)
        XCTAssertEqual(onBoard.phase, .onBoard)
        let alighting = store.stops[3].coordinate

        // 95 m away: outside the 80 m alighting radius, still on board.
        let far = try XCTUnwrap(TripProgress.advance(
            previous: onBoard,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(9 * 60 + 30),
            location: offset(alighting, meters: 95)
        ))
        XCTAssertEqual(far.phase, .onBoard)
        XCTAssertFalse(far.nearAlightingStop)
        XCTAssertEqual(far.rideIndex, 0)

        // Within 80 m after departure: alight and advance to the transfer walk
        // even though the scheduled arrival is later.
        let near = try XCTUnwrap(TripProgress.advance(
            previous: far,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(9 * 60 + 45),
            location: offset(alighting, meters: 75)
        ))
        XCTAssertEqual(near.phase, .transferWalk)
        XCTAssertEqual(near.rideIndex, 1)
    }

    func testProximityLatchesUseHysteresis() {
        // Boarding stop: enter at 40 m, release only beyond 64 m.
        XCTAssertTrue(TripProgress.latch(false, distance: 35, enter: 40, exit: 64))
        XCTAssertFalse(TripProgress.latch(false, distance: 45, enter: 40, exit: 64))
        XCTAssertTrue(TripProgress.latch(true, distance: 55, enter: 40, exit: 64))
        XCTAssertFalse(TripProgress.latch(true, distance: 70, enter: 40, exit: 64))

        // Alighting stop: enter at 80 m, release only beyond 128 m.
        XCTAssertTrue(TripProgress.latch(false, distance: 70, enter: 80, exit: 128))
        XCTAssertFalse(TripProgress.latch(false, distance: 90, enter: 80, exit: 128))
        XCTAssertTrue(TripProgress.latch(true, distance: 100, enter: 80, exit: 128))
        XCTAssertFalse(TripProgress.latch(true, distance: 140, enter: 80, exit: 128))

        // A missing GPS fix keeps the previous latch.
        XCTAssertTrue(TripProgress.latch(true, distance: nil, enter: 80, exit: 128))
        XCTAssertFalse(TripProgress.latch(false, distance: nil, enter: 80, exit: 128))
    }

    // MARK: Late buses

    func testLateBusStaysWaitingUntilLiveETAAndDelaysTheArrival() throws {
        let journey = makeTwoRideJourney()
        let firstRide = journey.rideLegs[0]
        // Scheduled departure is base + 8 min; the live bus is 10 min late
        // (expected at base + 18 min).
        let live = LiveBusArrival(
            id: "live-late-bus",
            vehicleID: "vehicle-1",
            vehicleLabel: "L1",
            expected: base.addingTimeInterval(18 * 60),
            minutes: 9,
            routeShortName: firstRide.routeShortName ?? "R1",
            boardingStopName: store.stops[1].name,
            isRealtime: true,
            stopsAway: 2,
            leaveInMinutes: nil
        )
        let etas = [firstRide.id: live]

        // After the scheduled departure but before the live ETA: still waiting.
        let beforeLive = try advance(previous: nil, journey: journey, at: 9 * 60, liveETA: etas)
        XCTAssertEqual(beforeLive.phase, .waitingAtStop)
        XCTAssertEqual(beforeLive.rideIndex, 0)

        let stillWaiting = try advance(previous: nil, journey: journey, at: 17 * 60, liveETA: etas)
        XCTAssertEqual(stillWaiting.phase, .waitingAtStop)

        // Board once the live ETA actually passes.
        let boarded = try advance(previous: nil, journey: journey, at: 18 * 60 + 30, liveETA: etas)
        XCTAssertEqual(boarded.phase, .onBoard)
        XCTAssertEqual(boarded.rideIndex, 0)

        // The bus leaves the boarding stop, so the live feed no longer reports
        // its ETA. The learned 10 min delay is carried: at the old scheduled
        // arrival (base + 18 min) the rider is still on board, not transferring.
        let feedDropped = try XCTUnwrap(TripProgress.advance(
            previous: boarded,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(23 * 60),
            location: nil
        ))
        XCTAssertEqual(feedDropped.phase, .onBoard)
        XCTAssertEqual(feedDropped.rideIndex, 0)
        XCTAssertGreaterThanOrEqual(feedDropped.rideDelay, 10 * 60 - 1)

        // Only once the delayed arrival (base + 28 min) is reached does the
        // trip leave leg 1. (The old schedule would already have moved on at
        // base + 18 min.)
        let delayedTransfer = try advance(
            previous: feedDropped,
            journey: journey,
            at: 28 * 60 + 10,
            location: nil
        )
        XCTAssertEqual(delayedTransfer.rideIndex, 1)
        XCTAssertEqual(delayedTransfer.phase, .onBoard)

        // A second, on-time leg is unaffected and the trip arrives on time.
        let arrived = try advance(
            previous: try advance(
                previous: delayedTransfer,
                journey: journey,
                at: 30 * 60,
                location: nil
            ),
            journey: journey,
            at: 38 * 60 + 30,
            location: nil
        )
        XCTAssertEqual(arrived.phase, .arrived)
        XCTAssertEqual(arrived.rideIndex, 1)
    }

    // MARK: Helpers

    private func advance(
        previous: TripProgress?,
        journey: TransitJourney,
        at seconds: TimeInterval,
        location: CLLocationCoordinate2D? = nil,
        liveETA: [String: LiveBusArrival] = [:]
    ) throws -> TripProgress {
        try XCTUnwrap(TripProgress.advance(
            previous: previous,
            journey: journey,
            store: store,
            now: base.addingTimeInterval(seconds),
            location: location,
            liveETA: liveETA
        ))
    }

    private func offset(
        _ coordinate: CLLocationCoordinate2D,
        meters: CLLocationDistance
    ) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: coordinate.latitude + meters / 111_320,
            longitude: coordinate.longitude
        )
    }

    /// Access walk 4 min -> leg 1 (dep +8, arr +18) -> transfer walk 3 min ->
    /// leg 2 (dep +26, arr +36) -> egress walk 2 min; destination at +38.
    private func makeTwoRideJourney() -> TransitJourney {
        let access = TransitJourneyLeg.walk(
            id: "walk-access",
            from: store.stops[0].coordinate,
            to: store.stops[1].coordinate,
            minutes: 4,
            title: "Walk to the stop"
        )
        let firstRide = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 3,
            departure: base.addingTimeInterval(8 * 60),
            arrival: base.addingTimeInterval(18 * 60),
            minutes: 10,
            stopCount: 2,
            routeShortName: "R1",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: [store.stops[1].coordinate, store.stops[3].coordinate]
        )
        let transfer = TransitJourneyLeg.walk(
            id: "walk-transfer",
            from: store.stops[3].coordinate,
            to: store.stops[4].coordinate,
            minutes: 3,
            title: "Walk to the next stop"
        )
        let secondRide = TransitJourneyLeg.ride(
            id: "ride-2",
            routeIndex: 1,
            direction: 0,
            boardingStopIndex: 4,
            alightingStopIndex: 6,
            departure: base.addingTimeInterval(26 * 60),
            arrival: base.addingTimeInterval(36 * 60),
            minutes: 10,
            stopCount: 2,
            routeShortName: "R2",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: [store.stops[4].coordinate, store.stops[6].coordinate]
        )
        let egress = TransitJourneyLeg.walk(
            id: "walk-egress",
            from: store.stops[6].coordinate,
            to: store.stops[7].coordinate,
            minutes: 2,
            title: "Walk to destination"
        )
        return TransitJourney(
            id: "progress-two-ride",
            legs: [access, firstRide, transfer, secondRide, egress],
            departure: base,
            arrival: base.addingTimeInterval(38 * 60),
            totalMinutes: 38,
            walkMinutes: 9,
            waitMinutes: 9,
            transferCount: 1,
            transfers: [("R2", store.stops[4].name)]
        )
    }
}
