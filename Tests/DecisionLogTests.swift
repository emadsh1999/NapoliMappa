import XCTest
@testable import HowToGo

final class DecisionLogTests: XCTestCase {
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        let name = "DecisionLogTests-\(UUID().uuidString)"
        suiteName = name
        defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HowToGoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDecisionRoundTripKeepsShownOptionsAndOverride() throws {
        let log = makeLog()
        let origin = JourneyCell(latitude: 40.8467, longitude: 14.2545)
        let destination = JourneyCell(latitude: 40.8518, longitude: 14.2681)
        let options = [
            option(id: "fastest", total: 24, mode: "bus", line: "151"),
            option(id: "chosen", total: 27, mode: "metro", line: "L1"),
        ]

        let decision = try XCTUnwrap(log.record(
            date: date(0),
            origin: origin,
            destination: destination,
            options: options,
            chosenOptionID: "chosen",
            systemFirstOptionID: "fastest",
            source: .selected
        ))

        XCTAssertEqual(decision.options.count, 2)
        XCTAssertEqual(decision.chosenOptionID, "chosen")
        XCTAssertEqual(decision.chosenMode, "metro")
        XCTAssertTrue(decision.wasOverride)
        XCTAssertEqual(decision.source, .selected)
        XCTAssertFalse(decision.isLegacy)

        let reloaded = makeLog()
        XCTAssertEqual(reloaded.count, 1)
        let saved = try XCTUnwrap(reloaded.allDecisions.first)
        XCTAssertEqual(saved.chosenOptionID, "chosen")
        XCTAssertEqual(saved.options.map(\.id), ["fastest", "chosen"])
        XCTAssertEqual(saved.options[0].lines, ["151"])
        XCTAssertEqual(saved.options[1].firstLegMode, "metro")
        XCTAssertTrue(saved.wasOverride)
    }

    func testRollingCapKeepsNewestDecisions() throws {
        let log = makeLog(maxDecisions: 3)
        for index in 0..<5 {
            log.record(
                date: date(TimeInterval(index)),
                origin: .unknown,
                destination: .unknown,
                options: [option(id: "o\(index)", total: 10 + index, mode: "bus", line: "151")],
                chosenOptionID: "o\(index)",
                systemFirstOptionID: "o\(index)",
                source: .selected
            )
        }
        XCTAssertEqual(log.count, 3)
        XCTAssertEqual(log.allDecisions.map { $0.chosenOptionID }, ["o2", "o3", "o4"])

        let reloaded = makeLog(maxDecisions: 3)
        XCTAssertEqual(reloaded.allDecisions.map { $0.chosenOptionID }, ["o2", "o3", "o4"])
    }

    func testOldTravelEventsAreMigratedOnceAsChosenOnlyAffinityRows() throws {
        let events = [
            TravelEvent(
                date: date(0),
                routeID: "ANM:151",
                direction: 0,
                boardingStopID: "ANM:1",
                destinationStopID: "ANM:2",
                mode: "bus"
            ),
            TravelEvent(
                date: date(60),
                routeID: "ANM:L1",
                direction: 1,
                boardingStopID: "ANM:3",
                destinationStopID: "ANM:4",
                mode: "metro"
            ),
        ]
        defaults.set(try JSONEncoder().encode(events), forKey: DecisionLog.legacyHistoryKey)

        let log = makeLog()
        XCTAssertEqual(log.count, 2)
        XCTAssertTrue(log.allDecisions.allSatisfy(\.isLegacy))
        XCTAssertTrue(log.trainingDecisions.isEmpty)
        XCTAssertEqual(log.allDecisions.map(\.chosenMode), ["bus", "metro"])
        XCTAssertTrue(log.allDecisions.allSatisfy { $0.options.count == 1 })

        // Reopening must not import the same old events twice.
        let reloaded = makeLog()
        XCTAssertEqual(reloaded.count, 2)
    }

    func testResetLearnedKeepsHistoryButStopsUsingItForTraining() throws {
        let log = makeLog()
        let vector = [0.1, 0.2, 0.3]
        let options = [
            option(id: "a", total: 10, mode: "bus", line: "151", vector: vector),
            option(id: "b", total: 12, mode: "metro", line: "L1", vector: vector),
        ]
        log.record(
            date: date(0),
            origin: .unknown,
            destination: .unknown,
            options: options,
            chosenOptionID: "b",
            systemFirstOptionID: "a",
            source: .selected
        )
        XCTAssertEqual(log.trainingDecisions.count, 1)

        log.resetLearned(at: date(120))
        XCTAssertEqual(log.count, 1, "reset keeps the auditable history")
        XCTAssertTrue(log.trainingDecisions.isEmpty, "pre-reset decisions must not retrain")

        log.record(
            date: date(180),
            origin: .unknown,
            destination: .unknown,
            options: options,
            chosenOptionID: "a",
            systemFirstOptionID: "a",
            source: .selected
        )
        XCTAssertEqual(log.trainingDecisions.count, 1)
        XCTAssertEqual(log.trainingDecisions.first?.chosenOptionID, "a")
    }

    func testDeleteHistoryRemovesDecisionsFileLegacyAndResetMarker() throws {
        let events = [
            TravelEvent(
                date: date(0),
                routeID: "ANM:151",
                direction: 0,
                boardingStopID: "ANM:1",
                destinationStopID: "ANM:2",
                mode: "bus"
            ),
        ]
        defaults.set(try JSONEncoder().encode(events), forKey: DecisionLog.legacyHistoryKey)
        let log = makeLog()
        XCTAssertEqual(log.count, 1)
        log.resetLearned()
        log.deleteHistory()

        XCTAssertEqual(log.count, 0)
        XCTAssertTrue(log.trainingDecisions.isEmpty)
        XCTAssertNil(defaults.data(forKey: DecisionLog.legacyHistoryKey))
        XCTAssertFalse(defaults.bool(forKey: DecisionLog.migrationKey))
        XCTAssertNil(defaults.object(forKey: DecisionLog.resetAtKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))

        let reloaded = makeLog()
        XCTAssertEqual(reloaded.count, 0)
    }

    func testPersonalisationIsOnByDefaultAndIgnoresLegacyStoredOff() throws {
        // An older install may still have the removed off-switch key stored.
        defaults.set(false, forKey: "personalisation_enabled_v1")
        let log = makeLog()
        XCTAssertTrue(log.isEnabled)
        XCTAssertTrue(makeLog().isEnabled)
    }

    func testLocationIsStoredAsCoarseCellAndZoneOnly() {
        let cell = JourneyCell(latitude: 40.84671, longitude: 14.25453)
        XCTAssertTrue(cell.isKnown)
        XCTAssertTrue(cell.zoneID.hasPrefix("grid-"))
        XCTAssertEqual(cell.cellID, "\(cell.latIndex):\(cell.lonIndex)")

        let nearby = JourneyCell(latitude: 40.84672, longitude: 14.25454)
        XCTAssertEqual(nearby.latIndex, cell.latIndex)
        XCTAssertEqual(nearby.lonIndex, cell.lonIndex)
        XCTAssertTrue(cell.isNear(nearby))

        let far = JourneyCell(latitude: 40.8600, longitude: 14.2700)
        XCTAssertFalse(cell.isNear(far))
    }

    // MARK: Helpers

    private var fileURL: URL {
        directory.appendingPathComponent("decisions.json")
    }

    private func makeLog(maxDecisions: Int = 2000) -> DecisionLog {
        DecisionLog(fileURL: fileURL, defaults: defaults, maxDecisions: maxDecisions)
    }

    private func date(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_797_240_000).addingTimeInterval(offset)
    }

    private func option(
        id: String,
        total: Int,
        mode: String,
        line: String,
        vector: [Double]? = nil
    ) -> JourneyOptionSnapshot {
        JourneyOptionSnapshot(
            id: id,
            totalMinutes: total,
            waitMinutes: 4,
            rideMinutes: total - 9,
            walkMinutes: 5,
            transfers: 0,
            modes: [mode],
            lines: [line],
            firstLegMode: mode,
            departure: date(600),
            walkToFirstStopMinutes: 5,
            crowding: nil,
            featureVector: vector
        )
    }
}
