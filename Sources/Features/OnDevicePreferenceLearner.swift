import Foundation

/// A tiny softmax/logistic preference learner that runs entirely on the phone.
///
/// Round 4 deliberately does not use Create ML: it is macOS-only. `MLUpdateTask`
/// could update a Core ML model on device, but an updatable model would have to
/// be generated and its update loop validated in the simulator. The hand-built
/// prior is already a single logistic layer, so this Swift SGD trainer is the
/// fallback the round explicitly allows. It uses the same `JourneyFeatures`
/// vector and the same `PreferenceScorer` interface, persists nothing outside
/// the app's private Documents directory and trains on-device in the
/// background.
struct LearnedPreferenceModel: Codable, Equatable, Sendable {
    var weights: [Double]
    var bias: Double
    var validationPassed: Bool
    var trainedDecisionCount: Int
    var learnedAccuracy: Double
    var priorAccuracy: Double
}

final class OnDevicePreferenceLearner: @unchecked Sendable {
    static let fileName = "PreferenceLearnedWeights.json"

    private let lock = NSLock()
    private let fileURL: URL?
    private let persistenceEnabled: Bool
    private let trainingEpochs = 60
    private let learningRate = 0.12
    private let l2Penalty = 0.002
    private(set) var model: LearnedPreferenceModel?
    private var isTraining = false

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        // Unit tests must not inherit a model from a previous simulator run.
        // Explicit URLs (used by learner persistence tests) stay enabled.
        let runningTests = NSClassFromString("XCTestCase") != nil
        self.persistenceEnabled = !(runningTests && fileURL == nil)
        if persistenceEnabled {
            load()
        }
    }

    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(fileName)
    }

    var isEnabled: Bool { model?.validationPassed == true }

    /// Weights used to explain a suggestion. Only a validated model is allowed
    /// to explain itself; otherwise the hand prior is the honest answer.
    var explanationWeights: [Double] {
        if let model, model.validationPassed { return model.weights }
        return PreferenceScorer.priorWeights
    }

    func needsRetraining(decisionCount: Int) -> Bool {
        guard decisionCount >= PersonalisationPolicy.minimumTrainingDecisions else {
            return false
        }
        guard let model else { return true }
        return decisionCount - model.trainedDecisionCount
            >= PersonalisationPolicy.retrainEveryDecisions
    }

    /// Trains on every completed decision. The chosen option is the positive
    /// class; every other shown option is a negative in a softmax over the list.
    /// The last 20% is held out and the learned ranking is only enabled when it
    /// beats the hand-weighted prior on that holdout.
    /// Runs the CPU-bound trainer on the generic executor. The result is still
    /// validated and stored by `train(decisions:)`.
    @concurrent
    nonisolated func trainOffMain(
        decisions: [JourneyDecision]
    ) async -> LearnedPreferenceModel? {
        train(decisions: decisions)
    }

    @discardableResult
    func train(decisions: [JourneyDecision]) -> LearnedPreferenceModel? {
        let usable = decisions
            .filter { decision in
                !decision.isLegacy
                    && decision.options.count >= 2
                    && decision.options.allSatisfy { $0.featureVector?.count == JourneyFeatures.names.count }
                    && decision.options.contains { $0.id == decision.chosenOptionID }
            }
            .sorted { $0.date < $1.date }
        guard usable.count >= PersonalisationPolicy.minimumTrainingDecisions else {
            return nil
        }

        lock.lock()
        guard !isTraining else {
            lock.unlock()
            return nil
        }
        isTraining = true
        lock.unlock()
        defer {
            lock.lock()
            isTraining = false
            lock.unlock()
        }

        let holdoutCount = max(
            1,
            Int((Double(usable.count) * PersonalisationPolicy.validationHoldoutFraction).rounded())
        )
        let split = max(1, usable.count - holdoutCount)
        let training = Array(usable.prefix(split))
        let holdout = Array(usable.suffix(holdoutCount))
        guard !training.isEmpty else { return nil }

        var weights = PreferenceScorer.priorWeights
        var bias = PreferenceScorer.priorBias

        for _ in 0..<trainingEpochs {
            for decision in training {
                let vectors = decision.options.compactMap(\.featureVector)
                guard vectors.count == decision.options.count,
                      let chosenIndex = decision.options.firstIndex(where: {
                          $0.id == decision.chosenOptionID
                      }) else { continue }

                let logits = vectors.map { vector in
                    zip(vector, weights).reduce(bias) { $0 + $1.0 * $1.1 }
                }
                let maxLogit = logits.max() ?? 0
                let exps = logits.map { exp($0 - maxLogit) }
                let sum = exps.reduce(0, +)
                guard sum > 0 else { continue }
                let probabilities = exps.map { $0 / sum }

                for (index, vector) in vectors.enumerated() {
                    let target = index == chosenIndex ? 1.0 : 0.0
                    var gradient = probabilities[index] - target
                    // An override is a strong negative for the suggestion, not
                    // just another unchosen option.
                    if decision.wasOverride,
                       decision.suggestedOptionID == decision.options[index].id {
                        gradient *= PersonalisationPolicy.overrideNegativeMultiplier
                    }
                    for featureIndex in weights.indices {
                        let regularizer = l2Penalty * weights[featureIndex] / Double(vectors.count)
                        weights[featureIndex] -= learningRate
                            * (gradient * vector[featureIndex] + regularizer)
                    }
                    bias -= learningRate * gradient
                }
            }
        }

        let learnedAccuracy = accuracy(
            decisions: holdout,
            weights: weights,
            bias: bias
        )
        let priorAccuracy = accuracy(
            decisions: holdout,
            weights: PreferenceScorer.priorWeights,
            bias: PreferenceScorer.priorBias
        )
        let result = LearnedPreferenceModel(
            weights: weights,
            bias: bias,
            validationPassed: learnedAccuracy > priorAccuracy,
            trainedDecisionCount: usable.count,
            learnedAccuracy: learnedAccuracy,
            priorAccuracy: priorAccuracy
        )

        lock.lock()
        model = result
        lock.unlock()
        save(result)
        return result
    }

    /// `w = min(0.7, decisions / 60)`; only learned models that beat the prior
    /// on the holdout can change the final score.
    func blendedScore(prior: Double, vector: [Double], trainingCount: Int) -> Double {
        lock.lock()
        let current = model
        lock.unlock()
        guard let current, current.validationPassed,
              vector.count == current.weights.count else {
            return prior
        }
        let weight = min(
            PersonalisationPolicy.maximumLearnedWeight,
            Double(max(0, trainingCount)) / Double(PersonalisationPolicy.decisionsForFullBlend)
        )
        guard weight > 0 else { return prior }
        let logit = zip(vector, current.weights).reduce(current.bias) { $0 + $1.0 * $1.1 }
        let learned = 1 / (1 + exp(-logit))
        return (1 - weight) * prior + weight * learned
    }

    func learnedScore(vector: [Double]) -> Double? {
        lock.lock()
        let current = model
        lock.unlock()
        guard let current, vector.count == current.weights.count else { return nil }
        let logit = zip(vector, current.weights).reduce(current.bias) { $0 + $1.0 * $1.1 }
        return 1 / (1 + exp(-logit))
    }

    func reset() {
        lock.lock()
        model = nil
        lock.unlock()
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    // MARK: - Validation

    private func accuracy(
        decisions: [JourneyDecision],
        weights: [Double],
        bias: Double
    ) -> Double {
        guard !decisions.isEmpty else { return 0 }
        var correct = 0
        for decision in decisions {
            guard let chosen = decision.options.first(where: {
                $0.id == decision.chosenOptionID
            }), let chosenVector = chosen.featureVector else { continue }
            var bestScore = zip(chosenVector, weights).reduce(bias) { $0 + $1.0 * $1.1 }
            var bestID = chosen.id
            for option in decision.options {
                guard let vector = option.featureVector else { continue }
                let score = zip(vector, weights).reduce(bias) { $0 + $1.0 * $1.1 }
                if score > bestScore + 1e-9 {
                    bestScore = score
                    bestID = option.id
                }
            }
            if bestID == chosen.id { correct += 1 }
        }
        return Double(correct) / Double(decisions.count)
    }

    // MARK: - Persistence

    private func load() {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(LearnedPreferenceModel.self, from: data),
              decoded.weights.count == JourneyFeatures.names.count else { return }
        model = decoded
    }

    private func save(_ model: LearnedPreferenceModel) {
        guard persistenceEnabled, let fileURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(model).write(to: fileURL, options: .atomic)
        } catch {
            // A failed write only loses learning; planning must still work.
        }
    }
}
