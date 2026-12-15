import XCTest
import CoreLocation
@testable import HowToGo

final class JourneyFeaturesTests: XCTestCase {
    private var store: TransitStore!
    private let base = Date(timeIntervalSince1970: 1_797_240_000)
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var directory: URL!

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
        suiteName = "JourneyFeaturesTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HowToGoFeatures-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testSameJourneyInTwoOriginsProducesDifferentLocationFeatures() {
        let journeys = [journey(
            id: "same",
            total: 22,
            wait: 5,
            walk: 4,
            transfers: 0,
            mode: .bus,
            routeIndex: 0
        )]
        // TEST:1 on route TEST:R1 is exactly here, so the nearest bus stop is
        // zero metres away; the far origin must be measurably worse.
        let near = CLLocationCoordinate2D(latitude: 40.842, longitude: 14.252)
        let far = CLLocationCoordinate2D(latitude: 40.8000, longitude: 14.1000)
        let destination = CLLocationCoordinate2D(latitude: 40.8600, longitude: 14.2700)

        let nearContext = JourneyContext.make(
            now: base,
            origin: near,
            destination: destination,
            originCell: JourneyCell(latitude: near.latitude, longitude: near.longitude),
            destinationCell: JourneyCell(latitude: destination.latitude, longitude: destination.longitude),
            store: store,
            decisions: makeLog()
        )
        let farContext = JourneyContext.make(
            now: base,
            origin: far,
            destination: destination,
            originCell: JourneyCell(latitude: far.latitude, longitude: far.longitude),
            destinationCell: JourneyCell(latitude: destination.latitude, longitude: destination.longitude),
            store: store,
            decisions: makeLog()
        )

        let nearFeatures = JourneyFeatures.make(
            for: journeys[0], in: journeys, context: nearContext,
            store: store, decisions: makeLog()
        )
        let farFeatures = JourneyFeatures.make(
            for: journeys[0], in: journeys, context: farContext,
            store: store, decisions: makeLog()
        )

        XCTAssertEqual(nearFeatures.busStopMeters, 0, accuracy: 0.0001)
        XCTAssertGreaterThan(farFeatures.busStopMeters, nearFeatures.busStopMeters)
        XCTAssertGreaterThan(farFeatures.distanceKm, nearFeatures.distanceKm)
        XCTAssertNotEqual(nearFeatures.vector, farFeatures.vector)
        XCTAssertEqual(nearFeatures.vector.count, JourneyFeatures.names.count)
    }

    func testRelativeFeaturesUseTheBestOptionInTheSameList() throws {
        let fastest = journey(id: "fast", total: 20, wait: 3, walk: 2, transfers: 0, mode: .bus, routeIndex: 0)
        let slow = journey(id: "slow", total: 35, wait: 8, walk: 8, transfers: 1, mode: .bus, routeIndex: 1)
        let middle = journey(id: "middle", total: 25, wait: 5, walk: 5, transfers: 0, mode: .metro, routeIndex: 2)
        let list = [fastest, slow, middle]
        let origin = CLLocationCoordinate2D(latitude: 40.8400, longitude: 14.2500)
        let destination = CLLocationCoordinate2D(latitude: 40.8600, longitude: 14.2700)
        let context = JourneyContext.make(
            now: base,
            origin: origin,
            destination: destination,
            originCell: JourneyCell(latitude: origin.latitude, longitude: origin.longitude),
            destinationCell: JourneyCell(latitude: destination.latitude, longitude: destination.longitude),
            store: store,
            decisions: makeLog()
        )
        let log = makeLog()

        let slowFeatures = JourneyFeatures.make(
            for: slow, in: list, context: context, store: store, decisions: log
        )
        XCTAssertEqual(slowFeatures.extraMinutes, 0.5, accuracy: 0.0001)
        XCTAssertEqual(slowFeatures.extraWalking, 6.0 / 20.0, accuracy: 0.0001)
        XCTAssertEqual(slowFeatures.extraTransfers, 0.5, accuracy: 0.0001)
        XCTAssertEqual(slowFeatures.transfers, 1.0 / 3.0, accuracy: 0.0001)

        let fastFeatures = JourneyFeatures.make(
            for: fastest, in: list, context: context, store: store, decisions: log
        )
        XCTAssertEqual(fastFeatures.extraMinutes, 0, accuracy: 0.0001)
        XCTAssertEqual(fastFeatures.extraWalking, 0, accuracy: 0.0001)
        XCTAssertEqual(fastFeatures.extraTransfers, 0, accuracy: 0.0001)
    }

    func testModeAndLineAffinityAreConditionedOnOriginZoneAndTime() throws {
        let log = makeLog()
        let morning = date(hour: 8)
        let originA = JourneyCell(latitude: 40.8400, longitude: 14.2500)
        let originB = JourneyCell(latitude: 40.9000, longitude: 14.3300)
        let destination = JourneyCell(latitude: 40.8600, longitude: 14.2700)

        for index in 0..<6 {
            log.record(decision(
                date: morning,
                origin: originA,
                destination: destination,
                options: [option(id: "bus\(index)", mode: "bus", line: "151")],
                chosen: "bus\(index)"
            ))
            log.record(decision(
                date: morning,
                origin: originB,
                destination: destination,
                options: [option(id: "metro\(index)", mode: "metro", line: "L1")],
                chosen: "metro\(index)"
            ))
        }

        let busAtA = log.originModeAffinity(mode: "bus", zone: originA.zoneID, hour: 8, weekend: false)
        let busAtB = log.originModeAffinity(mode: "bus", zone: originB.zoneID, hour: 8, weekend: false)
        let metroAtA = log.originModeAffinity(mode: "metro", zone: originA.zoneID, hour: 8, weekend: false)
        let metroAtB = log.originModeAffinity(mode: "metro", zone: originB.zoneID, hour: 8, weekend: false)
        let busLineAtA = log.originLineAffinity(line: "151", zone: originA.zoneID, hour: 8, weekend: false)
        let busLineAtB = log.originLineAffinity(line: "151", zone: originB.zoneID, hour: 8, weekend: false)

        XCTAssertGreaterThan(busAtA, metroAtA)
        XCTAssertGreaterThan(metroAtB, busAtB)
        XCTAssertGreaterThan(busLineAtA, busLineAtB)
        XCTAssertEqual(log.originModeAffinity(mode: "bus", zone: originA.zoneID, hour: 20, weekend: false), 0)
    }

    func testLegacyEventsContributeToTimeAffinityButNotLocationAffinity() throws {
        let events = [TravelEvent(
            date: date(hour: 8),
            routeID: "ANM:L1",
            direction: 0,
            boardingStopID: "ANM:1",
            destinationStopID: "ANM:2",
            mode: "metro"
        )]
        defaults.set(try JSONEncoder().encode(events), forKey: DecisionLog.legacyHistoryKey)
        let log = makeLog()

        XCTAssertGreaterThan(log.timeOfDayModeAffinity(mode: "metro", hour: 8, weekend: false), 0)
        XCTAssertEqual(log.originModeAffinity(mode: "metro", zone: "grid-x", hour: 8, weekend: false), 0)
        XCTAssertTrue(log.trainingDecisions.isEmpty)
    }

    // MARK: Helpers

    private func makeLog() -> DecisionLog {
        DecisionLog(
            fileURL: directory.appendingPathComponent("decisions.json"),
            defaults: defaults
        )
    }

    private func date(hour: Int) -> Date {
        var components = TransitClock.calendar.dateComponents(
            [.year, .month, .day],
            from: base
        )
        components.hour = hour
        components.minute = 0
        return TransitClock.calendar.date(from: components) ?? base
    }

    private func journey(
        id: String,
        total: Int,
        wait: Int,
        walk: Int,
        transfers: Int,
        mode: TransitMode,
        routeIndex: Int
    ) -> TransitJourney {
        let ride = TransitJourneyLeg.ride(
            id: "\(id)-ride",
            routeIndex: routeIndex,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 4,
            departure: base.addingTimeInterval(600),
            arrival: base.addingTimeInterval(600 + 1_200),
            minutes: total - wait - walk,
            stopCount: 4,
            routeShortName: "L\(routeIndex + 1)",
            headsign: "Destinazione",
            mode: mode,
            coordinates: []
        )
        let walkLeg = TransitJourneyLeg.walk(
            id: "\(id)-walk",
            from: store.stops[0].coordinate,
            to: store.stops[1].coordinate,
            minutes: walk,
            title: "Walk"
        )
        return TransitJourney(
            id: id,
            legs: [walkLeg, ride],
            departure: base,
            arrival: base.addingTimeInterval(TimeInterval(total * 60)),
            totalMinutes: total,
            walkMinutes: walk,
            waitMinutes: wait,
            transferCount: transfers,
            transfers: []
        )
    }

    private func option(id: String, mode: String, line: String) -> JourneyOptionSnapshot {
        JourneyOptionSnapshot(
            id: id,
            totalMinutes: 20,
            waitMinutes: 4,
            rideMinutes: 12,
            walkMinutes: 4,
            transfers: 0,
            modes: [mode],
            lines: [line],
            firstLegMode: mode,
            departure: base
        )
    }

    private func decision(
        date: Date,
        origin: JourneyCell,
        destination: JourneyCell,
        options: [JourneyOptionSnapshot],
        chosen: String
    ) -> JourneyDecision {
        JourneyDecision(
            date: date,
            origin: origin,
            destination: destination,
            options: options,
            chosenOptionID: chosen,
            systemFirstOptionID: options.first?.id,
            suggestedOptionID: options.first?.id,
            wasOverride: chosen != options.first?.id,
            source: .selected
        )
    }
}
