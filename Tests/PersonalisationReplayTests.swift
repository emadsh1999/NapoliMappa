import XCTest
@testable import HowToGo

final class PersonalisationReplayTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_797_240_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HowToGoReplay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSyntheticReplayKeepsFirstSuggestionCloseToFastest() {
        let decisions = syntheticLog(count: 60)
        let learner = OnDevicePreferenceLearner(
            fileURL: directory.appendingPathComponent("weights.json")
        )
        learner.train(decisions: Array(decisions.prefix(40)))
        let scorer = PreferenceScorer(learner: learner)

        let metrics = PersonalisationReplay.run(
            decisions: Array(decisions.suffix(20)),
            scorer: scorer,
            trainingCount: 40
        )

        XCTAssertEqual(metrics.decisions, 20)
        XCTAssertGreaterThanOrEqual(metrics.top1Agreement, 0.8)
        XCTAssertLessThanOrEqual(
            metrics.averageExtraMinutes,
            3,
            "the first suggestion must stay within the small extra-time bound"
        )
    }

    func testReplayReasonableSetNeverIncludesAFifteenMinuteSlowerBus() {
        let slowBus = option(
            id: "slow-bus",
            total: 40,
            metro: false,
            vector: vector(total: 40, metro: false, hour: 8)
        )
        let metro = option(
            id: "metro",
            total: 25,
            metro: true,
            vector: vector(total: 25, metro: true, hour: 8)
        )
        let decision = JourneyDecision(
            date: base,
            origin: JourneyCell(latitude: 40.842, longitude: 14.252),
            destination: JourneyCell(latitude: 40.860, longitude: 14.270),
            options: [slowBus, metro],
            chosenOptionID: metro.id,
            systemFirstOptionID: metro.id,
            suggestedOptionID: metro.id,
            wasOverride: false,
            source: .selected
        )
        let reasonable = PersonalisationReplay.reasonableOptions(decision)
        XCTAssertFalse(reasonable.contains { $0.id == slowBus.id })
        XCTAssertTrue(reasonable.contains { $0.id == metro.id })
    }

    // MARK: Fixtures

    private func syntheticLog(count: Int) -> [JourneyDecision] {
        (0..<count).map { index in
            let morning = index % 2 == 0
            let metroTotal = morning ? 22 : 24
            let busTotal = morning ? 20 : 22
            let metro = option(
                id: "metro-\(index)",
                total: metroTotal,
                metro: true,
                vector: vector(
                    total: Double(metroTotal),
                    metro: true,
                    originMetroAffinity: morning ? 0.10 : 0.0,
                    originBusAffinity: 0.05,
                    timeBusAffinity: morning ? 0.0 : 0.05,
                    timeMetroAffinity: morning ? 0.0 : 0.05,
                    hour: morning ? 8 : 19
                )
            )
            let bus = option(
                id: "bus-\(index)",
                total: busTotal,
                metro: false,
                vector: vector(
                    total: Double(busTotal),
                    metro: false,
                    originMetroAffinity: 0.05,
                    originBusAffinity: 0.05,
                    timeBusAffinity: morning ? 0.0 : 0.90,
                    timeMetroAffinity: morning ? 0.0 : 0.05,
                    hour: morning ? 8 : 19
                )
            )
            let chosen = morning ? metro : bus
            return JourneyDecision(
                date: base.addingTimeInterval(TimeInterval(index * 3_600)),
                origin: JourneyCell(latitude: 40.842, longitude: 14.252),
                destination: JourneyCell(latitude: 40.860, longitude: 14.270),
                options: [metro, bus],
                chosenOptionID: chosen.id,
                systemFirstOptionID: bus.id,
                suggestedOptionID: metro.id,
                wasOverride: chosen.id != metro.id,
                source: .selected
            )
        }
    }

    private func option(
        id: String,
        total: Int,
        metro: Bool,
        vector: [Double]
    ) -> JourneyOptionSnapshot {
        JourneyOptionSnapshot(
            id: id,
            totalMinutes: total,
            waitMinutes: 4,
            rideMinutes: total - 9,
            walkMinutes: 4,
            transfers: 0,
            modes: [metro ? "metro" : "bus"],
            lines: [id],
            firstLegMode: metro ? "metro" : "bus",
            departure: base,
            walkToFirstStopMinutes: 4,
            featureVector: vector
        )
    }

    private func vector(
        total: Double,
        metro: Bool,
        originMetroAffinity: Double = 0,
        originBusAffinity: Double = 0,
        timeBusAffinity: Double = 0,
        timeMetroAffinity: Double = 0,
        hour: Int
    ) -> [Double] {
        var vector = [Double](repeating: 0, count: JourneyFeatures.names.count)
        let radians = Double(hour % 24) / 24 * 2 * Double.pi
        vector[0] = sin(radians)
        vector[1] = cos(radians)
        vector[13] = total / 60
        vector[14] = 4.0 / 30.0
        vector[15] = (total - 9) / 60
        vector[16] = 4.0 / 20.0
        vector[21] = metro ? 0 : 1
        vector[22] = metro ? 1 : 0
        vector[29] = metro ? originMetroAffinity : originBusAffinity
        vector[30] = metro ? originMetroAffinity : originBusAffinity
        vector[33] = metro ? timeMetroAffinity : timeBusAffinity
        return vector
    }
}
