import Foundation
import CoreLocation
import Observation

/// Owns the local decision log, the preference scorer and the trained model.
/// Planning and UI ask this service for state; it never touches the network.
@MainActor
@Observable
final class PersonalisationService {
    let decisions: DecisionLog
    let scorer: PreferenceScorer
    private(set) var revision = 0

    @ObservationIgnored private var lastLoggedJourneyID: String?
    @ObservationIgnored var onTrainingCompleted: (() -> Void)?

    init(
        decisions: DecisionLog = DecisionLog(),
        scorer: PreferenceScorer = PreferenceScorer()
    ) {
        self.decisions = decisions
        self.scorer = scorer
    }

    var isEnabled: Bool { decisions.isEnabled }
    var decisionCount: Int { decisions.count }
    var trainingCount: Int { decisions.trainingDecisions.count }
    var isLearning: Bool {
        isEnabled && trainingCount < PersonalisationPolicy.learningDisplayThreshold
    }

    /// A new journey list starts without a logged pick.
    func prepareForNewList() {
        lastLoggedJourneyID = nil
    }

    func setEnabled(_ enabled: Bool) {
        decisions.isEnabled = enabled
        revision += 1
    }

    func resetLearning() {
        decisions.resetLearned()
        scorer.resetLearnedModel()
        lastLoggedJourneyID = nil
        revision += 1
    }

    func deleteHistory() {
        decisions.deleteHistory()
        scorer.resetLearnedModel()
        lastLoggedJourneyID = nil
        revision += 1
    }

    /// Logs the whole shown list once per user pick. Auto-previewing the first
    /// offer is not a decision; tapping an offer or following it is.
    func record(
        journey: TransitJourney,
        source: DecisionSource,
        shownJourneys: [TransitJourney],
        now: Date,
        origin: CLLocationCoordinate2D?,
        destination: RoutePlace,
        context: JourneyContext,
        store: TransitStore
    ) {
        guard isEnabled,
              !shownJourneys.isEmpty,
              journey.rideLegs.isEmpty == false,
              lastLoggedJourneyID != journey.id else { return }

        let options = shownJourneys.map {
            snapshot(for: $0, in: shownJourneys, context: context, store: store)
        }
        guard options.contains(where: { $0.id == journey.id }) else { return }

        decisions.record(
            date: now,
            origin: origin.map(JourneyCell.init) ?? .unknown,
            destination: JourneyCell(coordinate: destination.coordinate),
            options: options,
            chosenOptionID: journey.id,
            systemFirstOptionID: shownJourneys.first?.id,
            suggestedOptionID: shownJourneys.first?.id,
            wasExploration: shownJourneys.first?.isExploration == true,
            source: source
        )
        lastLoggedJourneyID = journey.id
        revision += 1
        trainIfNeeded()
    }

    /// Training starts only after a small batch of new decisions. The learner is
    /// cheap but still runs off the main actor; the result is validated on a
    /// holdout before the scorer uses it.
    func trainIfNeeded() {
        guard isEnabled else { return }
        let count = decisions.trainingDecisions.count
        guard scorer.learner.needsRetraining(decisionCount: count) else { return }
        let training = decisions.trainingDecisions
        let learner = scorer.learner
        Task.detached(priority: .utility) { [weak self] in
            learner.train(decisions: training)
            await MainActor.run {
                guard let self else { return }
                self.revision += 1
                self.onTrainingCompleted?()
            }
        }
    }

    private func snapshot(
        for journey: TransitJourney,
        in journeys: [TransitJourney],
        context: JourneyContext,
        store: TransitStore
    ) -> JourneyOptionSnapshot {
        let rides = journey.rideLegs
        let features = JourneyFeatures.make(
            for: journey,
            in: journeys,
            context: context,
            store: store,
            decisions: decisions
        )
        return JourneyOptionSnapshot(
            id: journey.id,
            totalMinutes: journey.totalMinutes,
            waitMinutes: journey.waitMinutes,
            rideMinutes: rides.reduce(0) { $0 + $1.minutes },
            walkMinutes: journey.walkMinutes,
            transfers: journey.transferCount,
            modes: rides.compactMap { $0.mode?.rawValue },
            lines: rides.compactMap(\.routeShortName),
            firstLegMode: rides.first?.mode?.rawValue,
            departure: journey.departure,
            walkToFirstStopMinutes: journey.legs.first(where: { $0.kind == .walk })?.minutes,
            crowding: nil,
            featureVector: features.vector
        )
    }
}
