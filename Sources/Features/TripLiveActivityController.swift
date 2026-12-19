@preconcurrency import ActivityKit
import Foundation

/// Thin wrapper around ActivityKit. The rest of the app only knows how to
/// start, update and end a trip activity.
@MainActor
final class TripLiveActivityController {
    private var activity: Activity<TripActivityAttributes>?

    var isActive: Bool { activity != nil }

    func start(
        attributes: TripActivityAttributes,
        state: TripActivityAttributes.ContentState,
        staleDate: Date
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if activity != nil {
            update(state: state, staleDate: staleDate)
            return
        }

        // A previous app process may have left an activity behind. Adopt the
        // one for this same journey and update it in place, so advancing from
        // leg 1 to leg 2 never flashes a second lock-screen card. Activities
        // for other journeys are replaced.
        let existing = Activity<TripActivityAttributes>.activities
        if let matching = existing.first(where: {
            $0.attributes.journeyID == attributes.journeyID
        }) {
            activity = matching
            update(state: state, staleDate: staleDate)
            for other in existing where other.id != matching.id {
                Task { await other.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }

        for old in existing {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }

        do {
            activity = try Activity<TripActivityAttributes>.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: staleDate),
                pushType: nil
            )
        } catch {
            activity = nil
        }
    }

    func update(state: TripActivityAttributes.ContentState, staleDate: Date) {
        guard let activity else { return }
        Task {
            await activity.update(ActivityContent(state: state, staleDate: staleDate))
        }
    }

    func finish(
        state: TripActivityAttributes.ContentState,
        staleDate: Date,
        dismissAt: Date
    ) {
        guard let activity else { return }
        self.activity = nil
        Task {
            await activity.end(
                ActivityContent(state: state, staleDate: staleDate),
                dismissalPolicy: .after(dismissAt)
            )
        }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
