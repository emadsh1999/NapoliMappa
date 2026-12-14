import XCTest
import CoreLocation
@testable import NapoliMappa

final class SensibleRoutePolicyTests: XCTestCase {
    private var store: TransitStore!
    private let base = Date(timeIntervalSince1970: 1_797_240_000) // fixed, only ordering matters

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
    }

    // MARK: Planner fixture

    func testFixturePlannerProducesPolicyCompliantJourneys() {
        let now = date(hour: 8, minute: 0)
        let destination = RoutePlace.stop(store.stops[7], index: 7)
        let journeys = TransitJourneyPlanner.plan(
            store: store,
            origin: store.stops[1].coordinate,
            destination: destination,
            now: now,
            history: TravelHistory(defaults: UserDefaults(suiteName: "policy-tests")!),
            scorer: PreferenceScorer()
        )

        XCTAssertFalse(journeys.isEmpty, "the fixture should produce at least one trip")
        XCTAssertTrue(journeys.allSatisfy { !$0.rideLegs.isEmpty })

        let sensible = SensibleRoutePolicy.filter(journeys, store: store)
        XCTAssertFalse(sensible.isEmpty)
        XCTAssertTrue(sensible.allSatisfy { $0.totalMinutes >= $0.walkMinutes })
        XCTAssertTrue(sensible.allSatisfy {
            SensibleRoutePolicy.metrics(for: $0, store: store).totalWalkMinutes <= 35
        })
    }

    // MARK: The documented 59-minute, three-vehicle journey

    func testDocumented59MinuteJourneyIsKeptWhenItIsTheOnlyOption() {
        let journey = documentedJourney()
        let metrics = SensibleRoutePolicy.metrics(for: journey, store: store)

        XCTAssertEqual(journey.totalMinutes, 59)
        XCTAssertEqual(metrics.firstWalkMinutes, 13)
        XCTAssertEqual(metrics.totalWalkMinutes, 16)
        XCTAssertEqual(metrics.walkingTransfers, 1)
        XCTAssertEqual(journey.rideLegs.count, 3)
        XCTAssertEqual(journey.transferCount, 2)

        // The strict first-walk limit rejects it...
        XCTAssertFalse(SensibleRoutePolicy.isSensible(
            journey,
            fastestMinutes: journey.totalMinutes,
            store: store
        ))
        // ...but a lone 13-minute walk is still better than no route at all.
        XCTAssertEqual(SensibleRoutePolicy.filter([journey], store: store).map(\.id), [journey.id])
    }

    func testFirstWalkOverTwelveIsDroppedWhenShorterOptionExists() {
        let longWalk = documentedJourney()
        let shortWalk = journey(
            id: "short-first-walk",
            legs: [
                walk("short-walk-1", from: store.stops[1].coordinate, to: store.stops[2].coordinate, minutes: 8),
                ride("short-ride-1", route: 0, board: 2, alight: 3, departure: 8, minutes: 13, stops: 20),
                ride("short-ride-2", route: 1, board: 3, alight: 5, departure: 21, minutes: 15, stops: 8),
                walk("short-walk-2", from: store.stops[5].coordinate, to: store.stops[6].coordinate, minutes: 3),
                ride("short-ride-3", route: 2, board: 6, alight: 7, departure: 33, minutes: 6, stops: 3),
            ],
            total: 61,
            walk: 11,
            wait: 9,
            transfers: 2
        )

        let result = SensibleRoutePolicy.filter([longWalk, shortWalk], store: store)
        XCTAssertEqual(result.map(\.id), [shortWalk.id])
    }

    // MARK: Hard and soft rules

    func testSingleStopTransferRideIsAlwaysDropped() {
        let silly = journey(
            id: "one-stop-transfer",
            legs: [
                walk("silly-walk-1", from: store.stops[0].coordinate, to: store.stops[1].coordinate, minutes: 2),
                ride("silly-ride-1", route: 0, board: 1, alight: 2, departure: 3, minutes: 2, stops: 1),
                ride("silly-ride-2", route: 1, board: 2, alight: 5, departure: 7, minutes: 15, stops: 6),
                walk("silly-walk-2", from: store.stops[5].coordinate, to: store.stops[7].coordinate, minutes: 5),
            ],
            total: 30,
            walk: 7,
            wait: 2,
            transfers: 1
        )
        XCTAssertTrue(SensibleRoutePolicy.filter([silly], store: store).isEmpty)
    }

    func testLongTransferWaitIsRelaxedRatherThanEmpty() {
        let slowTransfer = journey(
            id: "long-wait",
            legs: [
                walk("wait-walk-1", from: store.stops[0].coordinate, to: store.stops[1].coordinate, minutes: 2),
                ride("wait-ride-1", route: 0, board: 1, alight: 3, departure: 3, minutes: 10, stops: 5),
                ride("wait-ride-2", route: 1, board: 3, alight: 7, departure: 35, minutes: 15, stops: 5),
                walk("wait-walk-2", from: store.stops[7].coordinate, to: store.stops[7].coordinate, minutes: 0),
            ],
            total: 50,
            walk: 2,
            wait: 25,
            transfers: 1
        )

        XCTAssertFalse(SensibleRoutePolicy.isSensible(
            slowTransfer,
            fastestMinutes: slowTransfer.totalMinutes,
            store: store
        ))
        XCTAssertEqual(SensibleRoutePolicy.filter([slowTransfer], store: store).map(\.id), [slowTransfer.id])
    }

    func testBacktrackingIsDroppedWhenAnotherOptionExists() {
        let backwards = journey(
            id: "backwards",
            legs: [
                walk("back-walk-1", from: store.stops[0].coordinate, to: store.stops[3].coordinate, minutes: 2),
                // Rides from stop 3 back to stop 1, away from the destination.
                ride("back-ride", route: 0, board: 3, alight: 1, departure: 3, minutes: 5, stops: 5),
                walk("back-walk-2", from: store.stops[1].coordinate, to: store.stops[7].coordinate, minutes: 9),
            ],
            total: 20,
            walk: 11,
            wait: 1,
            transfers: 0
        )
        let forwards = journey(
            id: "forwards",
            legs: [
                walk("fwd-walk-1", from: store.stops[0].coordinate, to: store.stops[3].coordinate, minutes: 2),
                ride("fwd-ride", route: 1, board: 3, alight: 6, departure: 3, minutes: 5, stops: 5),
                walk("fwd-walk-2", from: store.stops[6].coordinate, to: store.stops[7].coordinate, minutes: 3),
            ],
            total: 20,
            walk: 5,
            wait: 1,
            transfers: 0
        )

        let metrics = SensibleRoutePolicy.metrics(for: backwards, store: store)
        XCTAssertGreaterThan(metrics.backtrackMetres, SensibleRoutePolicy.maxBacktrackMetres)
        XCTAssertEqual(
            SensibleRoutePolicy.filter([backwards, forwards], store: store).map(\.id),
            [forwards.id]
        )
    }

    func testFewerTransfersWinsWithinFiveMinutes() {
        let twoTransfers = journey(
            id: "two-transfers",
            legs: [
                walk("a-walk", from: store.stops[0].coordinate, to: store.stops[1].coordinate, minutes: 2),
                ride("a-1", route: 0, board: 1, alight: 2, departure: 3, minutes: 5, stops: 3),
                ride("a-2", route: 1, board: 2, alight: 4, departure: 9, minutes: 5, stops: 3),
                ride("a-3", route: 2, board: 4, alight: 7, departure: 15, minutes: 5, stops: 3),
                walk("a-exit", from: store.stops[7].coordinate, to: store.stops[7].coordinate, minutes: 0),
            ],
            total: 40,
            walk: 2,
            wait: 3,
            transfers: 2
        )
        let oneTransfer = journey(
            id: "one-transfer",
            legs: [
                walk("b-walk", from: store.stops[0].coordinate, to: store.stops[1].coordinate, minutes: 2),
                ride("b-1", route: 0, board: 1, alight: 3, departure: 3, minutes: 10, stops: 5),
                ride("b-2", route: 1, board: 3, alight: 7, departure: 14, minutes: 15, stops: 5),
                walk("b-exit", from: store.stops[7].coordinate, to: store.stops[7].coordinate, minutes: 0),
            ],
            total: 44,
            walk: 2,
            wait: 1,
            transfers: 1
        )

        let ordered = SensibleRoutePolicy.preferFewerTransfers([twoTransfers, oneTransfer])
        XCTAssertEqual(ordered.map(\.id), [oneTransfer.id, twoTransfers.id])
    }

    // MARK: Helpers

    /// 16 min walking, 9 min waiting, three vehicles, 2 transfers, 59 min total.
    /// Mirrors the journey captured in `docs/shot-transit.png`.
    private func documentedJourney() -> TransitJourney {
        journey(
            id: "documented-59",
            legs: [
                walk("doc-walk-1", from: store.stops[0].coordinate, to: store.stops[1].coordinate, minutes: 13),
                ride("doc-ride-1", route: 0, board: 1, alight: 3, departure: 20, minutes: 13, stops: 20, shortName: "612"),
                ride("doc-ride-2", route: 1, board: 3, alight: 5, departure: 33, minutes: 15, stops: 8, shortName: "151"),
                walk("doc-walk-transfer", from: store.stops[5].coordinate, to: store.stops[6].coordinate, minutes: 3),
                ride("doc-ride-3", route: 2, board: 6, alight: 7, departure: 53, minutes: 6, stops: 3, shortName: "L1"),
            ],
            total: 59,
            walk: 16,
            wait: 9,
            transfers: 2
        )
    }

    private func journey(
        id: String,
        legs: [TransitJourneyLeg],
        total: Int,
        walk: Int,
        wait: Int,
        transfers: Int
    ) -> TransitJourney {
        TransitJourney(
            id: id,
            legs: legs,
            departure: base,
            arrival: base.addingTimeInterval(TimeInterval(total * 60)),
            totalMinutes: total,
            walkMinutes: walk,
            waitMinutes: wait,
            transferCount: transfers,
            transfers: []
        )
    }

    private func walk(
        _ id: String,
        from: CLLocationCoordinate2D,
        to: CLLocationCoordinate2D,
        minutes: Int
    ) -> TransitJourneyLeg {
        .walk(id: id, from: from, to: to, minutes: minutes, title: id)
    }

    private func ride(
        _ id: String,
        route: Int,
        board: Int,
        alight: Int,
        departure: Int,
        minutes: Int,
        stops: Int,
        shortName: String? = nil
    ) -> TransitJourneyLeg {
        let start = base.addingTimeInterval(TimeInterval(departure * 60))
        let coordinates = [store.stops[board].coordinate, store.stops[alight].coordinate]
        return .ride(
            id: id,
            routeIndex: route,
            direction: 0,
            boardingStopIndex: board,
            alightingStopIndex: alight,
            departure: start,
            arrival: start.addingTimeInterval(TimeInterval(minutes * 60)),
            minutes: minutes,
            stopCount: stops,
            routeShortName: shortName ?? "R\(route + 1)",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: coordinates
        )
    }

    private func date(hour: Int, minute: Int) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 14
        components.hour = hour
        components.minute = minute
        components.timeZone = TimeZone(identifier: "Europe/Rome")
        return TransitClock.calendar.date(from: components)!
    }
}
