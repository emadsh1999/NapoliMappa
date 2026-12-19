import Foundation

/// The exact Live Activity payload built by the app and consumed by the
/// coordinator. Keeping it a value lets tests exercise throttling without
/// ActivityKit.
struct TripActivityPayload {
    let attributes: TripActivityAttributes
    let state: TripActivityAttributes.ContentState
    let staleDate: Date
}

/// Narrow seam over ActivityKit so the coordinator can be tested with a fake.
@MainActor
protocol TripLiveActivitySink: AnyObject {
    var isActive: Bool { get }
    func start(
        attributes: TripActivityAttributes,
        state: TripActivityAttributes.ContentState,
        staleDate: Date
    )
    func update(state: TripActivityAttributes.ContentState, staleDate: Date)
    /// Ends the activity with its final arrived state and a timed dismissal
    /// so the arrival card stays glanceable briefly, then disappears.
    func finish(
        state: TripActivityAttributes.ContentState,
        staleDate: Date,
        dismissAt: Date
    )
    func end()
}

extension TripLiveActivityController: TripLiveActivitySink {}

/// ActivityKit updates are expensive and rate-limited: a meaningful phase/ETA
/// change may update immediately, otherwise at most once every 15 seconds.
enum LiveActivityUpdatePolicy {
    static let minimumInterval: TimeInterval = 15

    static func shouldUpdate(
        previous: TripActivityAttributes.ContentState?,
        lastUpdate: Date?,
        current: Date,
        new: TripActivityAttributes.ContentState,
        minimumInterval: TimeInterval = minimumInterval
    ) -> Bool {
        guard let previous else { return true }
        if TripActivityChange.isMeaningful(from: previous, to: new) {
            return true
        }
        let elapsed = lastUpdate.map { current.timeIntervalSince($0) } ?? .infinity
        return elapsed >= minimumInterval
    }
}

/// Owns the trip-following side effects that are independent of map state:
/// quiet per-leg reminders, the Live Activity lifecycle and the watch trip
/// snapshot. `AppModel` still decides what a trip is and builds the payloads.
@MainActor
final class TripCoordinator {
    private let reminders: TripReminderScheduler
    private let liveActivity: TripLiveActivitySink
    private let watchSession: PhoneWatchSession
    private let defaults: UserDefaults

    private(set) var notificationsAuthorized = false
    private(set) var remindersEnabled: Bool
    private(set) var lastLiveActivityState: TripActivityAttributes.ContentState?
    private var lastLiveActivityUpdate: Date?

    init(
        reminders: TripReminderScheduler,
        liveActivity: TripLiveActivitySink,
        watchSession: PhoneWatchSession,
        defaults: UserDefaults = .standard,
        remindersEnabled: Bool? = nil
    ) {
        self.reminders = reminders
        self.liveActivity = liveActivity
        self.watchSession = watchSession
        self.defaults = defaults
        if let remindersEnabled {
            self.remindersEnabled = remindersEnabled
        } else if let saved = defaults.object(forKey: StorageKey.tripRemindersEnabled) as? Bool {
            self.remindersEnabled = saved
        } else {
            self.remindersEnabled = true
        }
    }

    func setRemindersEnabled(_ enabled: Bool) {
        guard remindersEnabled != enabled else { return }
        remindersEnabled = enabled
        defaults.set(enabled, forKey: StorageKey.tripRemindersEnabled)
    }

    /// Permission is requested only when the rider starts following a trip.
    /// Returns false without prompting when reminders are switched off.
    func requestAuthorizationIfNeeded() async -> Bool {
        guard remindersEnabled else { return false }
        let granted = await reminders.requestAuthorization()
        notificationsAuthorized = granted
        return granted
    }

    /// Replaces the upcoming per-leg reminders. Cancels everything when the
    /// rider has not granted permission or switched reminders off.
    func reconcileReminders(plans: [TripNotificationPlan], now: Date) {
        guard remindersEnabled, notificationsAuthorized else {
            cancelReminders()
            return
        }
        reminders.reconcile(plans: plans, now: now)
    }

    func cancelReminders() {
        reminders.cancelAll()
    }

    /// How long an arrived Live Activity stays on the Lock Screen before the
    /// system dismisses it automatically.
    static let arrivedDismissalDelay: TimeInterval = 60

    /// Starts, throttles, finishes on arrival or ends the Live Activity.
    /// Returns true when the trip reached the arrival phase so the caller can
    /// stop background location.
    @discardableResult
    func updateLiveActivity(payload: TripActivityPayload?, at current: Date) -> Bool {
        guard let payload else {
            let wasShowing = lastLiveActivityState != nil
            liveActivity.end()
            lastLiveActivityState = nil
            lastLiveActivityUpdate = nil
            if wasShowing {
                watchSession.publish(trip: nil)
            }
            return false
        }

        // Arrival is terminal: finish once with the final content and a timed
        // dismissal, then never start/update another activity for this ride.
        if payload.state.phase == .arrived {
            if lastLiveActivityState?.phase == .arrived {
                return true
            }
            if liveActivity.isActive {
                liveActivity.finish(
                    state: payload.state,
                    staleDate: payload.staleDate,
                    dismissAt: current.addingTimeInterval(Self.arrivedDismissalDelay)
                )
            }
            lastLiveActivityState = payload.state
            lastLiveActivityUpdate = current
            watchSession.publish(trip: WatchTripSnapshot(
                journeyID: payload.attributes.journeyID,
                state: payload.state
            ))
            return true
        }

        if liveActivity.isActive {
            guard LiveActivityUpdatePolicy.shouldUpdate(
                previous: lastLiveActivityState,
                lastUpdate: lastLiveActivityUpdate,
                current: current,
                new: payload.state
            ) else { return false }
            liveActivity.update(state: payload.state, staleDate: payload.staleDate)
        } else {
            liveActivity.start(
                attributes: payload.attributes,
                state: payload.state,
                staleDate: payload.staleDate
            )
        }

        lastLiveActivityState = payload.state
        lastLiveActivityUpdate = current
        watchSession.publish(trip: WatchTripSnapshot(
            journeyID: payload.attributes.journeyID,
            state: payload.state
        ))
        return false
    }

    /// Ends the activity and clears the watch card when a trip is cancelled,
    /// replaced or reset.
    func endLiveActivity() {
        liveActivity.end()
        lastLiveActivityState = nil
        lastLiveActivityUpdate = nil
        watchSession.publish(trip: nil)
    }

    // MARK: - Payload builders

    /// The one payload both the Live Activity and the watch render from the
    /// current `TripProgress` leg. Any ride mode is allowed; only a current
    /// ANM surface bus can supply live ETA/stops-away data.
    static func activityPayload(
        journey: TransitJourney,
        progress: TripProgress,
        store: TransitStore,
        destinationName: String,
        live: LiveBusArrival?,
        stopsRemaining: Int?,
        at current: Date,
        navigation: TripNavigationInstruction? = nil
    ) -> TripActivityPayload? {
        guard let attributes = TripActivityBuilder.attributes(
            for: journey,
            store: store,
            originName: "Your location",
            destinationName: destinationName
        ),
        let state = TripActivityBuilder.state(
            for: journey,
            progress: progress,
            store: store,
            live: live,
            stopsRemaining: stopsRemaining,
            destinationName: destinationName,
            at: current,
            navigation: navigation
        ) else { return nil }

        return TripActivityPayload(
            attributes: attributes,
            state: state,
            staleDate: TripActivityBuilder.staleDate(for: journey, now: current)
        )
    }

    static func notificationPlans(
        journey: TransitJourney,
        progress: TripProgress?,
        store: TransitStore,
        liveETA: [String: LiveBusArrival],
        now: Date
    ) -> [TripNotificationPlan] {
        TripNotificationPlanner.plans(
            for: journey,
            progress: progress,
            store: store,
            liveETA: liveETA,
            now: now
        )
    }
}
