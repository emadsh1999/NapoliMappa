import Foundation

/// Offline replay of personalised ranking over a decision log. It is used by the
/// unit tests and by anyone auditing the learner without touching the phone's
/// live state. No network or UI is involved.
///
/// The replay deliberately uses the same reasonable-set limits and the same
/// `PreferenceScorer` blend as the app. It measures:
/// - top-1 agreement: how often the first suggestion matches the real choice;
/// - average extra minutes: how much slower the first suggestion is than the
///   fastest option in the same list.
struct PersonalisationReplayMetrics: Equatable, Sendable {
    let decisions: Int
    let top1Agreement: Double
    let averageExtraMinutes: Double
}

enum PersonalisationReplay {
    static func run(
        decisions: [JourneyDecision],
        scorer: PreferenceScorer,
        trainingCount: Int
    ) -> PersonalisationReplayMetrics {
        let usable = decisions.filter { decision in
            !decision.isLegacy
                && decision.options.count >= 2
                && decision.options.contains { $0.id == decision.chosenOptionID }
                && decision.options.allSatisfy {
                    $0.featureVector?.count == JourneyFeatures.names.count
                }
        }
        guard !usable.isEmpty else {
            return PersonalisationReplayMetrics(
                decisions: 0,
                top1Agreement: 0,
                averageExtraMinutes: 0
            )
        }

        var agreed = 0
        var extraMinutes = 0
        for decision in usable {
            let reasonable = reasonableOptions(decision)
            guard let fastest = reasonable.min(by: {
                $0.totalMinutes < $1.totalMinutes
            }) else { continue }

            let suggested = reasonable.max { lhs, rhs in
                let lhsScore = score(lhs, scorer: scorer, trainingCount: trainingCount)
                let rhsScore = score(rhs, scorer: scorer, trainingCount: trainingCount)
                if abs(lhsScore - rhsScore) > 0.0001 { return lhsScore < rhsScore }
                return lhs.totalMinutes > rhs.totalMinutes
            } ?? fastest

            if suggested.id == decision.chosenOptionID { agreed += 1 }
            extraMinutes += max(0, suggested.totalMinutes - fastest.totalMinutes)
        }

        return PersonalisationReplayMetrics(
            decisions: usable.count,
            top1Agreement: Double(agreed) / Double(usable.count),
            averageExtraMinutes: Double(extraMinutes) / Double(usable.count)
        )
    }

    /// Mirrors `PersonalisationPolicy.reasonableSet` without constructing
    /// display legs: regret, walking limits and transfers.
    static func reasonableOptions(_ decision: JourneyDecision) -> [JourneyOptionSnapshot] {
        guard let fastest = decision.options.min(by: {
            $0.totalMinutes < $1.totalMinutes
        }) else { return [] }
        let fewestTransfers = decision.options.map(\.transfers).min() ?? 0
        let regret = max(
            PersonalisationPolicy.maximumRegretMinutes,
            Int((Double(fastest.totalMinutes) * PersonalisationPolicy.maximumRegretFraction).rounded())
        )
        let filtered = decision.options.filter { option in
            if option.id == fastest.id { return true }
            guard option.walkMinutes <= PersonalisationPolicy.maximumTotalWalkMinutes else {
                return false
            }
            if let firstWalk = option.walkToFirstStopMinutes,
               firstWalk > PersonalisationPolicy.maximumFirstWalkMinutes {
                return false
            }
            guard option.transfers <= fewestTransfers + PersonalisationPolicy.maximumTransfersAboveFewest else {
                return false
            }
            return option.totalMinutes <= fastest.totalMinutes + regret
        }
        return filtered.isEmpty ? [fastest] : filtered
    }

    private static func score(
        _ option: JourneyOptionSnapshot,
        scorer: PreferenceScorer,
        trainingCount: Int
    ) -> Double {
        guard let vector = option.featureVector else {
            return -Double.greatestFiniteMagnitude
        }
        return scorer.score(vector: vector, trainingCount: trainingCount)
    }
}
