import Foundation

/// Every threshold and blend constant used by personalisation lives here so the
/// rule layer and the learner cannot quietly disagree.
///
/// The policy is deliberately conservative: it may only reorder options that a
/// rider would already consider. It never makes a much slower, longer-walking
/// or transfer-heavy trip the first suggestion.
struct PersonalisationPolicy {
    // MARK: Learning/UI

    /// Show “Learning your preferences: N trips” until this many real decisions.
    static let learningDisplayThreshold = 20
    /// Do not let personalisation move the fastest option off the top until the
    /// log has a few real choices. Cold start therefore matches the old
    /// sensible/fastest list.
    static let minimumDecisionsForPersonalisedFirst = 3
    /// Full learned weight is reached after this many decisions.
    static let decisionsForFullBlend = 60
    /// The learned component never exceeds this share of the final score.
    static let maximumLearnedWeight = 0.7
    /// Retrain the on-device learner after this many new decisions.
    static let retrainEveryDecisions = 5
    /// Do not train before this many usable decisions.
    static let minimumTrainingDecisions = 10
    /// Last share of decisions held out to decide whether learned ranking is
    /// actually better than the prior.
    static let validationHoldoutFraction = 0.2

    // MARK: Reasonable set

    /// An option may be slower than the fastest by at most this many minutes…
    static let maximumRegretMinutes = 10
    /// …or this fraction of the fastest trip, whichever is larger.
    static let maximumRegretFraction = 0.25
    /// Never offer more transfers than the best option plus this many.
    static let maximumTransfersAboveFewest = 1
    /// Reuse the same walking limits as the sensible-route layer.
    static let maximumFirstWalkMinutes = SensibleRoutePolicy.maxFirstWalkMinutes
    static let maximumTotalWalkMinutes = SensibleRoutePolicy.maxTotalWalkMinutes

    // MARK: Strong habit corrections

    /// A different option this much faster…
    static let clearlyBetterMinutes = 8
    /// …and this much faster in proportion…
    static let clearlyBetterFraction = 0.30
    /// …or a habitual option that needs a walk this long is not protected.
    static let habitualLongWalkMinutes = 12
    /// Keep near-equal options when a habit is corrected, so the rider still
    /// has a choice.
    static let nearEqualMinutes = 3

    // MARK: Exploration

    /// Only start exploring after the habitual mode has led this many times.
    static let explorationAfterHabitStreak = 4
    /// Explore roughly once in this many logged decisions.
    static let explorationEveryDecisions = 10
    /// Exploration is allowed only when alternatives are this close.
    static let explorationQualityWindowMinutes = 3
    /// A mode must have been chosen at least this often to count as a habit.
    static let minimumHabitChoices = 3
    /// An override is a strong negative for the suggestion, not just one of the
    /// ordinary unchosen options.
    static let overrideNegativeMultiplier = 1.5

    // MARK: - Reasonable set

    /// The options the rider would consider before any learning. The fastest
    /// option is always kept, even when its walk is unusually long, because a
    /// list with no fastest option looks broken.
    static func reasonableSet(
        _ journeys: [TransitJourney],
        store: TransitStore
    ) -> [TransitJourney] {
        guard let fastest = journeys.min(by: { $0.totalMinutes < $1.totalMinutes }) else {
            return []
        }
        let fewestTransfers = journeys.map(\.transferCount).min() ?? 0
        let regret = max(
            maximumRegretMinutes,
            Int((Double(fastest.totalMinutes) * maximumRegretFraction).rounded())
        )
        let filtered = journeys.filter { journey in
            if journey.id == fastest.id { return true }
            let metrics = SensibleRoutePolicy.metrics(for: journey, store: store)
            guard metrics.firstWalkMinutes <= maximumFirstWalkMinutes else { return false }
            guard metrics.totalWalkMinutes <= maximumTotalWalkMinutes else { return false }
            guard journey.transferCount <= fewestTransfers + maximumTransfersAboveFewest else {
                return false
            }
            return journey.totalMinutes <= fastest.totalMinutes + regret
        }
        return filtered.isEmpty ? [fastest] : filtered
    }

    // MARK: - Habit

    /// The mode the rider has chosen most often near this origin. Habit is only
    /// a rule-layer input; it is never a global feature in the learner.
    static func habitualMode(
        _ decisions: [JourneyDecision],
        context: JourneyContext
    ) -> String? {
        let real = decisions.filter { !$0.isLegacy }
        guard !real.isEmpty else { return nil }
        let local = real.filter { $0.origin.isNear(context.originCell) }
        let pool = local.count >= minimumHabitChoices ? local : real
        var counts: [String: Int] = [:]
        for decision in pool.suffix(20) {
            guard let mode = decision.chosenMode else { continue }
            counts[mode, default: 0] += 1
        }
        guard let best = counts.max(by: { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            return lhs.key > rhs.key
        }), best.value >= minimumHabitChoices else {
            return nil
        }
        return best.key
    }

    /// How many consecutive suggestions led with this mode.
    static func habitStreak(_ decisions: [JourneyDecision], mode: String) -> Int {
        var streak = 0
        for decision in decisions.reversed() where !decision.isLegacy {
            let leading = decision.suggestedMode ?? decision.chosenMode
            guard leading == mode else { break }
            streak += 1
        }
        return streak
    }

    static func mode(of journey: TransitJourney) -> String? {
        journey.primaryRide?.mode?.rawValue
    }

    // MARK: - Suggestion

    struct Suggestion {
        let ordered: [TransitJourney]
        let suggestedID: String
        let isExploration: Bool
    }

    /// Applies the rule layer to a reasonable set. `scores` are prior or blended
    /// scores for each journey; they only break ties inside the allowed set.
    static func suggest(
        _ journeys: [TransitJourney],
        scores: [String: Double],
        context: JourneyContext,
        decisions: [JourneyDecision],
        enabled: Bool
    ) -> Suggestion? {
        guard let fastest = journeys.min(by: { $0.totalMinutes < $1.totalMinutes }) else {
            return nil
        }

        let realDecisions = decisions.filter { !$0.isLegacy }
        let canReorder = enabled && realDecisions.count >= minimumDecisionsForPersonalisedFirst
        let habit = enabled ? habitualMode(decisions, context: context) : nil

        var allowed = journeys
        var suggested = fastest
        var exploring = false

        if canReorder, let habit,
           let habitBest = journeys
            .filter({ mode(of: $0) == habit })
            .min(by: { $0.totalMinutes < $1.totalMinutes }),
           isClearlyBetter(fastest, than: habitBest) {
            // The habit is not defended when another option is decisively
            // better: keep only that option and its near-equals.
            allowed = journeys.filter {
                $0.totalMinutes <= fastest.totalMinutes + nearEqualMinutes
            }
            if allowed.isEmpty { allowed = [fastest] }
            suggested = fastest
        } else if canReorder {
            // Inside the reasonable set, the highest score may now lead. The
            // fastest option remains in the list.
            suggested = journeys.max { lhs, rhs in
                let lhsScore = scores[lhs.id] ?? 0
                let rhsScore = scores[rhs.id] ?? 0
                if abs(lhsScore - rhsScore) > 0.0001 { return lhsScore < rhsScore }
                return lhs.totalMinutes > rhs.totalMinutes
            } ?? fastest
            if !allowed.contains(where: { $0.id == suggested.id }) {
                suggested = fastest
            }
        }

        if canReorder, let habit, mode(of: suggested) == habit {
            let streak = habitStreak(decisions, mode: habit)
            let due = realDecisions.count > 0
                && realDecisions.count % explorationEveryDecisions == 0
                && streak >= explorationAfterHabitStreak
            if due {
                let alternative = journeys
                    .filter {
                        mode(of: $0) != habit
                            && $0.totalMinutes <= suggested.totalMinutes + explorationQualityWindowMinutes
                    }
                    .max { lhs, rhs in
                        let lhsScore = scores[lhs.id] ?? 0
                        let rhsScore = scores[rhs.id] ?? 0
                        if abs(lhsScore - rhsScore) > 0.0001 { return lhsScore < rhsScore }
                        return lhs.totalMinutes > rhs.totalMinutes
                    }
                if let alternative {
                    suggested = alternative
                    exploring = true
                }
            }
        }

        // The fastest option is never dropped from the visible list.
        if !allowed.contains(where: { $0.id == fastest.id }) {
            allowed.append(fastest)
        }

        var rest = allowed.filter { $0.id != suggested.id }
        rest.sort { lhs, rhs in
            if !canReorder {
                if lhs.totalMinutes != rhs.totalMinutes { return lhs.totalMinutes < rhs.totalMinutes }
                return lhs.transferCount < rhs.transferCount
            }
            let lhsScore = scores[lhs.id] ?? 0
            let rhsScore = scores[rhs.id] ?? 0
            if abs(lhsScore - rhsScore) > 0.0001 { return lhsScore > rhsScore }
            if lhs.totalMinutes != rhs.totalMinutes { return lhs.totalMinutes < rhs.totalMinutes }
            return lhs.transferCount < rhs.transferCount
        }
        let ordered = [suggested] + rest
        return Suggestion(
            ordered: ordered,
            suggestedID: suggested.id,
            isExploration: exploring
        )
    }

    /// True when `better` is decisively better than a habitual option: at least
    /// 8 minutes and 30% faster, or the habit needs a long first walk.
    static func isClearlyBetter(_ better: TransitJourney, than habitual: TransitJourney) -> Bool {
        let saved = habitual.totalMinutes - better.totalMinutes
        guard saved > 0 else { return false }
        let proportional = Double(saved) / Double(max(1, habitual.totalMinutes))
        if saved >= clearlyBetterMinutes && proportional >= clearlyBetterFraction {
            return true
        }
        let habitualFirstWalk = habitual.legs.first?.kind == .walk
            ? habitual.legs.first?.minutes ?? 0
            : 0
        let betterFirstWalk = better.legs.first?.kind == .walk
            ? better.legs.first?.minutes ?? 0
            : 0
        return habitualFirstWalk >= habitualLongWalkMinutes
            && betterFirstWalk + 4 <= habitualFirstWalk
    }

    // MARK: - Explanation

    /// Picks the feature that contributed most to putting `suggested` ahead of
    /// the fastest option. The labels are deliberately short and concrete; they
    /// explain the ranking, not a black box.
    static func reason(
        suggested: TransitJourney,
        suggestedFeatures: JourneyFeatures,
        fastest: TransitJourney,
        fastestFeatures: JourneyFeatures,
        weights: [Double]
    ) -> String {
        if suggested.id == fastest.id { return "Fastest" }

        let suggestedVector = suggestedFeatures.vector
        let fastestVector = fastestFeatures.vector
        let labels: [Int: String] = [
            13: "Fastest",
            14: "Shorter wait",
            15: "Less time on board",
            16: "Shorter walk",
            17: "Fewer changes",
            18: "Fastest",
            19: "Shorter walk",
            20: "Fewer changes",
            21: "Bus is faster from here",
            22: "Metro is faster from here",
            23: "Train is faster from here",
            24: "Tram is faster from here",
            25: "Funicular is faster from here",
            26: "Filobus is faster from here",
            27: "Metro or train is faster from here",
            29: "You usually take this here",
            30: "You usually take this here",
            31: "You usually take this line here",
            32: "You usually take this line here",
            33: "You usually take this here",
            34: "You took this recently",
        ]

        var best: (index: Int, contribution: Double)?
        for index in weights.indices where index < suggestedVector.count
            && index < fastestVector.count {
            let delta = suggestedVector[index] - fastestVector[index]
            let contribution = delta * weights[index]
            if contribution > (best?.contribution ?? 0.0001) {
                best = (index, contribution)
            }
        }
        if let best, let label = labels[best.index] {
            return label
        }
        if suggested.totalMinutes <= fastest.totalMinutes + nearEqualMinutes {
            return "Almost as fast"
        }
        return "Best for you"
    }
}
