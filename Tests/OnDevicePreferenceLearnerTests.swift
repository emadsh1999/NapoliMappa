import XCTest
@testable import HowToGo

final class OnDevicePreferenceLearnerTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_797_240_000)
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HowToGoLearner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testMorningMetroEveningBusUserIsLearnedWithinFortyDecisions() {
        let learner = makeLearner()
        let decisions = scenarioDecisions(count: 40)
        let model = learner.train(decisions: decisions)

        XCTAssertNotNil(model)
        XCTAssertTrue(
            model?.validationPassed == true,
            "learned \(model?.learnedAccuracy ?? -1) vs prior \(model?.priorAccuracy ?? -1)"
        )
        XCTAssertGreaterThanOrEqual(model?.trainedDecisionCount ?? 0, 40)

        let morningMetro = vector(total: 27, metro: true, originMetroAffinity: 0.10, originBusAffinity: 0.05, hour: 8)
        let morningBus = vector(total: 20, metro: false, originMetroAffinity: 0.05, originBusAffinity: 0.05, hour: 8)
        let eveningBus = vector(total: 22, metro: false, timeBusAffinity: 0.90, timeMetroAffinity: 0.05, hour: 19)
        let eveningMetro = vector(total: 30, metro: true, timeBusAffinity: 0.05, timeMetroAffinity: 0.05, hour: 19)

        XCTAssertGreaterThan(
            try XCTUnwrap(learner.learnedScore(vector: morningMetro)),
            try XCTUnwrap(learner.learnedScore(vector: morningBus))
        )
        XCTAssertGreaterThan(
            try XCTUnwrap(learner.learnedScore(vector: eveningBus)),
            try XCTUnwrap(learner.learnedScore(vector: eveningMetro))
        )
    }

    func testLearnedBlendIsBoundedAndNeverExceedsMaximumWeight() {
        let learner = makeLearner()
        learner.train(decisions: scenarioDecisions(count: 40))
        let vector = vector(total: 20, metro: false, hour: 8)
        let prior = 0.25
        let learned = learner.learnedScore(vector: vector) ?? prior
        let blended = learner.blendedScore(prior: prior, vector: vector, trainingCount: 600)
        XCTAssertGreaterThanOrEqual(blended, min(prior, learned) - 1e-9)
        XCTAssertLessThanOrEqual(blended, max(prior, learned) + 1e-9)
        XCTAssertEqual(
            blended,
            0.3 * prior + 0.7 * learned,
            accuracy: 1e-9
        )
    }

    func testValidationKeepsPriorWhenLearnedRankingDoesNotBeatIt() {
        let learner = makeLearner()
        // The same pair of vectors is chosen alternately, so neither prior nor
        // learner can beat a coin flip. The learner must not be enabled.
        let ambiguity = scenarioDecisions(count: 10) + reversedScenarioDecisions(count: 10)
        let model = learner.train(decisions: ambiguity)
        XCTAssertEqual(model?.validationPassed, false)
        XCTAssertFalse(learner.isEnabled)
        XCTAssertEqual(
            learner.blendedScore(prior: 0.4, vector: vector(total: 20, metro: false, hour: 8), trainingCount: 20),
            0.4
        )
    }

    func testResetReturnsToPriorAndRemovesPersistedWeights() {
        let url = directory.appendingPathComponent("weights.json")
        let learner = OnDevicePreferenceLearner(fileURL: url)
        learner.train(decisions: scenarioDecisions(count: 40))
        XCTAssertNotNil(learner.model)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        learner.reset()
        XCTAssertNil(learner.model)
        XCTAssertFalse(learner.isEnabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let vector = vector(total: 25, metro: true, hour: 8)
        XCTAssertEqual(
            learner.blendedScore(prior: 0.33, vector: vector, trainingCount: 40),
            0.33
        )
    }

    func testPersistedModelLoadsAndTrainsOnlyAfterABatch() {
        let url = directory.appendingPathComponent("weights.json")
        let first = OnDevicePreferenceLearner(fileURL: url)
        first.train(decisions: scenarioDecisions(count: 40))
        XCTAssertTrue(first.isEnabled)

        let reloaded = OnDevicePreferenceLearner(fileURL: url)
        XCTAssertEqual(reloaded.model, first.model)
        XCTAssertFalse(reloaded.needsRetraining(decisionCount: 42))
        XCTAssertTrue(reloaded.needsRetraining(
            decisionCount: 40 + PersonalisationPolicy.retrainEveryDecisions
        ))
    }

    // MARK: Fixtures

    private func makeLearner() -> OnDevicePreferenceLearner {
        OnDevicePreferenceLearner(fileURL: directory.appendingPathComponent("weights.json"))
    }

    private func scenarioDecisions(count: Int) -> [JourneyDecision] {
        (0..<count).map { index in
            let morning = index % 2 == 0
            let chosenMetro = morning
            return decision(
                index: index,
                chosenMetro: chosenMetro,
                morning: morning
            )
        }
    }

    private func reversedScenarioDecisions(count: Int) -> [JourneyDecision] {
        (0..<count).map { index in
            let morning = index % 2 == 0
            return decision(
                index: index + 100,
                chosenMetro: !morning,
                morning: morning
            )
        }
    }

    private func decision(index: Int, chosenMetro: Bool, morning: Bool) -> JourneyDecision {
        let hour = morning ? 8 : 19
        let metro = option(
            id: "metro-\(index)",
            vector: vector(
                total: morning ? 27 : 30,
                metro: true,
                originMetroAffinity: morning ? 0.10 : 0.0,
                originBusAffinity: 0.05,
                timeBusAffinity: morning ? 0.0 : 0.05,
                timeMetroAffinity: morning ? 0.0 : 0.05,
                hour: hour
            )
        )
        let bus = option(
            id: "bus-\(index)",
            vector: vector(
                total: morning ? 20 : 22,
                metro: false,
                originMetroAffinity: 0.05,
                originBusAffinity: 0.05,
                timeBusAffinity: morning ? 0.0 : 0.90,
                timeMetroAffinity: morning ? 0.0 : 0.05,
                hour: hour
            )
        )
        let options = [metro, bus]
        let chosen = chosenMetro ? metro.id : bus.id
        return JourneyDecision(
            date: base.addingTimeInterval(TimeInterval(index * 3_600)),
            origin: JourneyCell(latitude: 40.842, longitude: 14.252),
            destination: JourneyCell(latitude: 40.860, longitude: 14.270),
            options: options,
            chosenOptionID: chosen,
            systemFirstOptionID: options.first?.id,
            suggestedOptionID: options.first?.id,
            wasOverride: chosen != options.first?.id,
            wasExploration: false,
            source: .selected
        )
    }

    private func option(id: String, vector: [Double]) -> JourneyOptionSnapshot {
        JourneyOptionSnapshot(
            id: id,
            totalMinutes: 20,
            waitMinutes: 4,
            rideMinutes: 12,
            walkMinutes: 4,
            transfers: 0,
            modes: [vector[22] > 0 ? "metro" : "bus"],
            lines: [id],
            firstLegMode: vector[22] > 0 ? "metro" : "bus",
            departure: base,
            featureVector: vector
        )
    }

    /// Builds a vector in `JourneyFeatures.names` order.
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
        vector[15] = 12.0 / 60.0
        vector[16] = 4.0 / 20.0
        vector[17] = 0
        vector[18] = 0
        vector[19] = 0
        vector[20] = 0
        vector[21] = metro ? 0 : 1
        vector[22] = metro ? 1 : 0
        vector[29] = metro ? originMetroAffinity : originBusAffinity
        vector[30] = metro ? originMetroAffinity : originBusAffinity
        vector[33] = metro ? timeMetroAffinity : timeBusAffinity
        return vector
    }
}
