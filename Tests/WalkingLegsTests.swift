import XCTest
import CoreLocation
@testable import HowToGo

/// Round 8 Step 7: door-to-door walking access, long-walk honesty and the
/// dotted approximate fallback. The bundled timetable is used where real
/// geography matters (nearest five stops including a metro entrance, demo
/// origin 400–800 m from the nearest stop); the tiny fixture keeps the long
/// walk and walk-only checks fast and deterministic.
final class WalkingLegsTests: XCTestCase {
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

    private var bundled: TransitStore { Self.bundledStore }
    /// Reproducible demo origin ~477 m from the nearest stop (PISACANE):
    /// inside the requested 400–800 m band.
    private let demoOrigin = CLLocationCoordinate2D(latitude: 40.8410, longitude: 14.2650)

    private func fixtureStore() throws -> TransitStore {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try TransitStore(contentsOf: url)
    }

    private func date(hour: Int, minute: Int) throws -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 16
        components.hour = hour
        components.minute = minute
        return try XCTUnwrap(TransitClock.calendar.date(from: components))
    }

    // MARK: Nearest five access stops

    func testDemoOriginIs400To800MetresFromNearestStop() throws {
        let nearest = try XCTUnwrap(bundled.stops(near: demoOrigin, within: 5_000).first)
        XCTAssertEqual(bundled.stop(at: nearest.index)?.name, "PISACANE")
        XCTAssertGreaterThanOrEqual(nearest.distance, 400, "demo origin must be at least 400 m from the nearest stop")
        XCTAssertLessThanOrEqual(nearest.distance, 800, "demo origin must be at most 800 m from the nearest stop")
    }

    func testAccessPolicyConsidersNearestFiveWithinAKilometreAndIncludesAMetroStation() throws {
        let radius: CLLocationDistance = 1_000
        let rawNearestFive = Array(bundled.stops(near: demoOrigin, within: radius).prefix(5))
        XCTAssertEqual(rawNearestFive.count, 5)
        XCTAssertFalse(
            rawNearestFive.contains { AccessStopPolicy.isStation($0.index, in: bundled) },
            "the raw five nearest stops are surface stops, so the station rule has to act"
        )

        let candidates = AccessStopPolicy.candidates(store: bundled, near: demoOrigin, radius: radius)
        XCTAssertEqual(candidates.count, 5, "the planner considers exactly the nearest five")
        XCTAssertEqual(candidates.map(\.distance), candidates.map(\.distance).sorted())
        XCTAssertEqual(candidates.first?.index, rawNearestFive.first?.index)
        XCTAssertTrue(candidates.allSatisfy { $0.distance <= radius })

        let stations = candidates.filter { AccessStopPolicy.isStation($0.index, in: bundled) }
        XCTAssertEqual(stations.count, 1, "a metro/rail entrance inside the radius must not be hidden by five bus stops")
        let station = try XCTUnwrap(stations.first)
        XCTAssertEqual(bundled.stop(at: station.index)?.name, "DUOMO")
        XCTAssertLessThanOrEqual(station.distance, radius)
        XCTAssertGreaterThan(
            station.distance,
            rawNearestFive[3].distance,
            "the station replaces the farthest of the five surface picks rather than growing the list"
        )
        XCTAssertEqual(
            Set(candidates.map(\.index)).intersection(rawNearestFive.map(\.index)).count,
            4,
            "four nearest surface stops stay, the farthest surface pick is replaced by the station"
        )

        // Without a station inside the radius the five nearest stops are used as-is.
        let limited = AccessStopPolicy.candidates(store: bundled, near: demoOrigin, radius: 650)
        XCTAssertEqual(limited.count, 5)
        XCTAssertTrue(limited.allSatisfy { $0.distance <= 650 })
        XCTAssertTrue(limited.allSatisfy { !AccessStopPolicy.isStation($0.index, in: bundled) })
    }

    func testStationModesIncludeMetroRailAndFunicular() {
        XCTAssertEqual(AccessStopPolicy.stationModes, [.metro, .rail, .funicular])
        XCTAssertEqual(AccessStopPolicy.maxStops, 5)
        XCTAssertEqual(AccessStopPolicy.maxWalkDistance, 1_000)
    }

    // MARK: Far origin and door-to-door journeys

    func testFarOriginTransitJourneyBeginsAndEndsWithWalkLegsAndIncludesWalkMinutesInTotal() throws {
        let now = try date(hour: 12, minute: 0)
        let destinationIndex = try XCTUnwrap(bundled.stops.indices.first {
            bundled.stops[$0].name.caseInsensitiveCompare("PIAZZA GARIBALDI") == .orderedSame
        })
        let destination = RoutePlace.stop(bundled.stops[destinationIndex], index: destinationIndex)
        let journeys = TransitJourneyPlanner.plan(
            store: bundled,
            origin: demoOrigin,
            destination: destination,
            now: now,
            scorer: PreferenceScorer()
        )

        XCTAssertFalse(journeys.isEmpty, "the demo origin should reach Garibaldi by transit")
        let transit = journeys.filter { !$0.isWalkOnly }
        XCTAssertFalse(transit.isEmpty)
        XCTAssertFalse(journeys.contains { $0.isWalkOnly }, "a 6-minute access walk needs no Long walk / Walk only fallback")

        for journey in transit {
            let first = try XCTUnwrap(journey.legs.first, "journey must start with the access walk")
            let last = try XCTUnwrap(journey.legs.last, "journey must end with the egress walk")
            XCTAssertEqual(first.kind, .walk, "every transit journey begins with walking")
            XCTAssertEqual(last.kind, .walk, "every transit journey ends with walking")
            let boardStop = journey.primaryRide?.boardingStopIndex.flatMap { bundled.stop(at: $0) }
            XCTAssertEqual(first.walkTargetName, boardStop?.name)
            XCTAssertEqual(last.walkTargetName, destination.name)
            XCTAssertGreaterThanOrEqual(first.minutes, 4)
            XCTAssertLessThanOrEqual(first.minutes, 10)
            XCTAssertEqual(journey.walkMinutes, journey.legs.filter { $0.kind == .walk }.reduce(0) { $0 + $1.minutes })
            let rideMinutes = journey.rideLegs.reduce(0) { $0 + $1.minutes }
            XCTAssertGreaterThanOrEqual(
                journey.totalMinutes,
                journey.walkMinutes + rideMinutes,
                "door-to-door total includes the walk minutes"
            )
            XCTAssertFalse(journey.isLongWalk)
        }

        // Resolving the first walk with MapKit geometry and steps must feed the
        // same walk minutes into the leg, itinerary total and Live Activity.
        let top = try XCTUnwrap(journeys.first)
        let access = try XCTUnwrap(top.legs.first)
        let boardCoordinate = try XCTUnwrap(
            top.primaryRide?.boardingStopIndex.flatMap { bundled.stop(at: $0)?.coordinate }
        )
        let midpoint = CLLocationCoordinate2D(
            latitude: (demoOrigin.latitude + boardCoordinate.latitude) / 2 + 0.0003,
            longitude: (demoOrigin.longitude + boardCoordinate.longitude) / 2 + 0.0003
        )
        let steps = [
            WalkingStep(instruction: "Turn right onto Via Toledo", distanceMeters: 180),
            WalkingStep(instruction: "Turn left toward PISACANE", distanceMeters: 310)
        ]
        let resolvedMinutes = max(1, access.minutes + 1)
        let real = WalkingRoute(
            coordinates: [demoOrigin, midpoint, boardCoordinate],
            distanceMeters: 500,
            minutes: resolvedMinutes,
            isApproximate: false,
            steps: steps
        )
        let refined = top.updatingWalking(using: [access.id: real])
        let refinedAccess = try XCTUnwrap(refined.legs.first)
        XCTAssertGreaterThan(refinedAccess.coordinates.count, 2, "real street geometry replaces the two-point estimate")
        XCTAssertEqual(refinedAccess.walkSteps, steps)
        XCTAssertEqual(refinedAccess.minutes, resolvedMinutes)
        XCTAssertEqual(refinedAccess.walkDistanceMeters, 500)
        XCTAssertFalse(refinedAccess.isApproximateWalk)
        XCTAssertEqual(refined.walkMinutes, top.walkMinutes - access.minutes + resolvedMinutes)
        XCTAssertEqual(refined.totalMinutes, top.totalMinutes + resolvedMinutes - access.minutes)
        let ride = try XCTUnwrap(refined.rideLegs.first)
        XCTAssertEqual(TripActivityBuilder.walkMinutesBefore(ride, in: refined), resolvedMinutes)
        let overlay = JourneyOverlayBuilder.makeOverlay(
            for: refined,
            walkingRoutes: [access.id: real],
            store: bundled
        )
        let walkSegment = try XCTUnwrap(overlay.segments.first {
            if case .walking = $0.style { return true }
            return false
        })
        XCTAssertEqual(walkSegment.style, .walking(approximate: false))
        XCTAssertEqual(walkSegment.coordinates.count, 3)
    }

    func testDoorToDoorRankingCountsTheWalkToTheStop() throws {
        // Two synthetic options with identical ride arrival but different
        // opening walks: the one needing less walking has the smaller total.
        let now = try date(hour: 9, minute: 0)
        let store = try fixtureStore()
        let origin = store.stops[0].coordinate
        let board = store.stops[1].coordinate
        func journey(id: String, walk: Int) -> TransitJourney {
            let access = TransitJourneyLeg.walk(
                id: "walk-\(id)",
                from: origin,
                to: board,
                minutes: walk,
                title: "Walk to Corso A",
                targetName: "Corso A"
            )
            let rideLeg = TransitJourneyLeg.ride(
                id: "ride-\(id)",
                routeIndex: 0,
                direction: 0,
                boardingStopIndex: 1,
                alightingStopIndex: 2,
                departure: now.addingTimeInterval(TimeInterval(walk * 60)),
                arrival: now.addingTimeInterval(TimeInterval((walk + 10) * 60)),
                minutes: 10,
                stopCount: 1,
                routeShortName: "R1",
                headsign: "Piazza A",
                mode: .bus,
                coordinates: [board, store.stops[2].coordinate]
            )
            let total = walk + 10
            return TransitJourney(
                id: id,
                legs: [access, rideLeg],
                departure: now,
                arrival: now.addingTimeInterval(TimeInterval(total * 60)),
                totalMinutes: total,
                walkMinutes: walk,
                waitMinutes: 0,
                transferCount: 0,
                transfers: []
            )
        }
        let farWalk = journey(id: "far-walk", walk: 14)
        let nearWalk = journey(id: "near-walk", walk: 6)
        XCTAssertEqual(farWalk.totalMinutes, 24)
        XCTAssertEqual(nearWalk.totalMinutes, 16)
        let context = JourneyContext.make(
            now: now,
            origin: origin,
            destination: store.stops[2].coordinate,
            originCell: JourneyCell(coordinate: origin),
            destinationCell: JourneyCell(coordinate: store.stops[2].coordinate),
            store: store
        )
        let ranked = TransitJourneyPlanner.rank(
            [farWalk, nearWalk],
            store: store,
            context: context,
            decisions: nil,
            scorer: PreferenceScorer()
        )
        XCTAssertEqual(ranked.first?.id, "near-walk")
        XCTAssertEqual(ranked.first?.isFastest, true)
        XCTAssertEqual(farWalk.isLongWalk, false)
        XCTAssertEqual(journey(id: "threshold-15", walk: 15).isLongWalk, false)
        XCTAssertEqual(journey(id: "threshold-16", walk: 16).isLongWalk, true)
    }

    // MARK: Long walk + Walk only

    func testLongWalkIsStillOfferedAndFlaggedWithAWalkOnlyAlternative() throws {
        let store = try fixtureStore()
        // 07:30 leaves time for the 19-minute walk before the 08:00 R1 run.
        let now = try date(hour: 7, minute: 30)
        let origin = CLLocationCoordinate2D(latitude: 40.84, longitude: 14.232)
        let destination = RoutePlace.stop(store.stops[7], index: 7)
        let nearest = try XCTUnwrap(store.stops(near: origin, within: 5_000).first)
        XCTAssertGreaterThan(
            TransitJourneyPlanner.walkingMinutes(nearest.distance),
            WalkingComfort.longWalkMinutes,
            "fixture origin must need more than 15 minutes to reach even the nearest stop"
        )

        let journeys = TransitJourneyPlanner.plan(
            store: store,
            origin: origin,
            destination: destination,
            now: now,
            scorer: PreferenceScorer()
        )
        let transit = journeys.filter { !$0.isWalkOnly }
        XCTAssertFalse(transit.isEmpty, "a long walk must still be suggested, not dropped")
        XCTAssertTrue(transit.allSatisfy { $0.isLongWalk }, "every transit option from this origin has a long walk")
        XCTAssertTrue(transit.allSatisfy { ($0.legs.first?.minutes ?? 0) > WalkingComfort.longWalkMinutes })
        XCTAssertTrue(transit.allSatisfy { $0.legs.first?.kind == .walk })
        XCTAssertTrue(transit.allSatisfy { $0.legs.last?.kind == .walk })

        let walkOnly = journeys.filter(\.isWalkOnly)
        XCTAssertEqual(walkOnly.count, 1, "one Walk only alternative is appended")
        let direct = try XCTUnwrap(walkOnly.first)
        XCTAssertEqual(journeys.last?.id, direct.id, "Walk only follows the ranked transit options")
        XCTAssertTrue(direct.isWalkOnly)
        XCTAssertFalse(direct.isFastest)
        XCTAssertFalse(direct.isRecommended)
        XCTAssertFalse(LiveCapability.supportsTripActivity(direct), "Walk only cannot start trip navigation or a Live Activity")
        XCTAssertEqual(direct.legs.count, 1)
        XCTAssertEqual(direct.legs.first?.kind, .walk)
        XCTAssertEqual(direct.legs.first?.walkTargetName, destination.name)
        XCTAssertEqual(direct.walkMinutes, direct.totalMinutes)
        XCTAssertEqual(direct.waitMinutes, 0)
        XCTAssertEqual(direct.transferCount, 0)
        XCTAssertTrue(
            TripNotificationPlanner.plans(for: direct, progress: nil, store: store, now: now).isEmpty,
            "Walk only schedules no ride reminders"
        )

        // Ranking never promotes the walking alternative above transit options.
        let context = JourneyContext.make(
            now: now,
            origin: origin,
            destination: destination.coordinate,
            originCell: JourneyCell(coordinate: origin),
            destinationCell: JourneyCell(coordinate: destination.coordinate),
            store: store
        )
        let ranked = TransitJourneyPlanner.rank(
            journeys,
            store: store,
            context: context,
            decisions: nil,
            scorer: PreferenceScorer()
        )
        XCTAssertEqual(ranked.last?.id, direct.id)
        XCTAssertEqual(ranked.last?.isFastest, false)
        XCTAssertEqual(ranked.last?.isRecommended, false)
        XCTAssertEqual(ranked.dropLast().map(\.id), transit.map(\.id))

        // A near origin with a short walk gets no Walk only alternative.
        let shortOrigin = store.stops[0].coordinate
        let shortJourneys = TransitJourneyPlanner.plan(
            store: store,
            origin: shortOrigin,
            destination: destination,
            now: now,
            scorer: PreferenceScorer()
        )
        XCTAssertFalse(shortJourneys.isEmpty)
        XCTAssertFalse(shortJourneys.contains { $0.isWalkOnly })
        XCTAssertTrue(shortJourneys.allSatisfy { !$0.isLongWalk })
    }

    // MARK: Headline copy

    @MainActor
    func testWalkHeadlineListsMinutesAndTargetForStopsAndDestination() throws {
        let store = try fixtureStore()
        let access = TransitJourneyLeg.walk(
            id: "w-access",
            from: store.stops[0].coordinate,
            to: store.stops[1].coordinate,
            minutes: 7,
            title: "Walk to Corso A",
            targetName: "Corso A"
        )
        XCTAssertEqual(TransitItinerary.walkHeadlineText(for: access), "Walk 7 min to Corso A")

        let egress = TransitJourneyLeg.walk(
            id: "w-egress",
            from: store.stops[5].coordinate,
            to: store.stops[7].coordinate,
            minutes: 3,
            title: "Walk to destination",
            targetName: "Destinazione"
        )
        XCTAssertEqual(TransitItinerary.walkHeadlineText(for: egress), "Walk 3 min to Destinazione")

        let transfer = TransitJourneyLeg.walk(
            id: "w-transfer",
            from: store.stops[3].coordinate,
            to: store.stops[4].coordinate,
            minutes: 2,
            title: "Transfer at Incrocio B",
            detail: "Wait for R2",
            targetName: "Via B"
        )
        XCTAssertEqual(TransitItinerary.walkHeadlineText(for: transfer), "Transfer at Incrocio B")

        let arrived = TransitJourneyLeg.walk(
            id: "w-arrived",
            from: store.stops[7].coordinate,
            to: store.stops[7].coordinate,
            minutes: 0,
            title: "You have arrived",
            targetName: "Destinazione"
        )
        XCTAssertEqual(TransitItinerary.walkHeadlineText(for: arrived), "You have arrived")
        XCTAssertNil(TransitItinerary.walkHeadlineText(for: nil))
    }

    @MainActor
    func testWalkOnlyLegIsLabelledWithDestinationAndMinutes() throws {
        let store = try fixtureStore()
        let destination = RoutePlace.stop(store.stops[7], index: 7)
        let origin = CLLocationCoordinate2D(latitude: 40.84, longitude: 14.232)
        let now = try date(hour: 8, minute: 0)
        let direct = WalkOnlyAlternative.make(origin: origin, destination: destination, now: now)
        let leg = try XCTUnwrap(direct.legs.first)
        XCTAssertEqual(
            TransitItinerary.walkHeadlineText(for: leg),
            "Walk \(direct.totalMinutes) min to \(destination.name)"
        )
    }
}
