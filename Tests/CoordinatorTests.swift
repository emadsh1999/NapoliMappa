import Testing
import Foundation
@testable import HowToGo

@MainActor
private final class TestReminderCenter: TripReminderCenter {
    var authorizationRequests = 0
    var granted = true
    var added: [TripReminderRequest] = []
    var pendingIDs: Set<String> = []
    var deliveredIDs: Set<String> = []

    func requestAuthorization() async -> Bool {
        authorizationRequests += 1
        return granted
    }

    func add(_ request: TripReminderRequest) {
        added.append(request)
        pendingIDs.insert(request.identifier)
    }

    func removePending(ids: [String]) {
        for id in ids { pendingIDs.remove(id) }
    }

    func removeDelivered(ids: [String]) {
        for id in ids { deliveredIDs.remove(id) }
    }
}

@MainActor
private final class TestLiveActivitySink: TripLiveActivitySink {
    private(set) var isActive = false
    private(set) var starts = 0
    private(set) var updates = 0
    private(set) var finishes = 0
    private(set) var ends = 0
    private(set) var lastState: TripActivityAttributes.ContentState?
    private(set) var lastStaleDate: Date?
    private(set) var lastDismissAt: Date?

    func start(
        attributes: TripActivityAttributes,
        state: TripActivityAttributes.ContentState,
        staleDate: Date
    ) {
        starts += 1
        isActive = true
        lastState = state
    }

    func update(state: TripActivityAttributes.ContentState, staleDate: Date) {
        updates += 1
        lastState = state
        lastStaleDate = staleDate
    }

    func finish(
        state: TripActivityAttributes.ContentState,
        staleDate: Date,
        dismissAt: Date
    ) {
        finishes += 1
        isActive = false
        lastState = state
        lastStaleDate = staleDate
        lastDismissAt = dismissAt
    }

    func end() {
        if isActive { ends += 1 }
        isActive = false
        lastState = nil
    }
}

private actor FetchRecorder {
    private(set) var calls = 0
    private(set) var snapshots: [ANMRealtimeSnapshot] = []
    private(set) var holds: [CheckedContinuation<Void, Never>] = []
    var shouldHold = false
    var shouldFail = false
    let snapshot: ANMRealtimeSnapshot

    init(snapshot: ANMRealtimeSnapshot) {
        self.snapshot = snapshot
    }

    func setHold(_ hold: Bool) { shouldHold = hold }
    func setFail(_ fail: Bool) { shouldFail = fail }

    func fetch() async throws -> ANMRealtimeSnapshot {
        calls += 1
        if shouldHold {
            await withCheckedContinuation { continuation in
                holds.append(continuation)
            }
        }
        if shouldFail {
            throw URLError(.notConnectedToInternet)
        }
        snapshots.append(snapshot)
        return snapshot
    }

    func releaseAll() {
        let pending = holds
        holds = []
        for hold in pending { hold.resume() }
    }
}

@Suite("Realtime coordinator")
@MainActor
struct RealtimeCoordinatorTests {
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    private func snapshot(at date: Date) -> ANMRealtimeSnapshot {
        ANMRealtimeSnapshot(vehicles: [], stopUpdates: [:], fetchedAt: date)
    }

    private func waitUntil(_ condition: @escaping @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            await Task.yield()
        }
        return await condition()
    }

    @Test("Poll policy waits a full 15 seconds, skips background without a trip and allows background while riding")
    func pollPolicy() {
        #expect(RealtimePollPolicy.shouldPoll(
            now: base,
            lastAttempt: nil,
            isFetching: false,
            isSceneActive: true,
            isRiding: false,
            interval: 15
        ))
        #expect(!RealtimePollPolicy.shouldPoll(
            now: base,
            lastAttempt: nil,
            isFetching: false,
            isSceneActive: false,
            isRiding: false,
            interval: 15
        ))
        #expect(RealtimePollPolicy.shouldPoll(
            now: base,
            lastAttempt: nil,
            isFetching: false,
            isSceneActive: false,
            isRiding: true,
            interval: 15
        ))
        #expect(!RealtimePollPolicy.shouldPoll(
            now: base.addingTimeInterval(14.9),
            lastAttempt: base,
            isFetching: false,
            isSceneActive: true,
            isRiding: false,
            interval: 15
        ))
        #expect(RealtimePollPolicy.shouldPoll(
            now: base.addingTimeInterval(15),
            lastAttempt: base,
            isFetching: false,
            isSceneActive: true,
            isRiding: false,
            interval: 15
        ))
        #expect(!RealtimePollPolicy.shouldPoll(
            now: base.addingTimeInterval(30),
            lastAttempt: base,
            isFetching: true,
            isSceneActive: true,
            isRiding: false,
            interval: 15
        ))
    }

    @Test("Backgrounded idle app never starts a fetch and poll is throttled to one per interval")
    func backgroundIdleSkipsFetchAndThrottles() async {
        let recorder = FetchRecorder(
            snapshot: ANMRealtimeSnapshot(vehicles: [], stopUpdates: [:], fetchedAt: base)
        )
        let coordinator = RealtimeCoordinator(interval: 15) {
            try await recorder.fetch()
        }
        var outcomes: [RealtimePollOutcome] = []

        let skipped = coordinator.pollIfNeeded(
            now: base,
            isSceneActive: false,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { outcomes.append($0) }
        )
        #expect(!skipped)
        #expect(await recorder.calls == 0)

        let started = coordinator.pollIfNeeded(
            now: base,
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { outcomes.append($0) }
        )
        #expect(started)
        #expect(await waitUntil { outcomes.count == 1 })
        #expect(await recorder.calls == 1)

        let throttled = coordinator.pollIfNeeded(
            now: base.addingTimeInterval(14),
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { outcomes.append($0) }
        )
        #expect(!throttled)
        #expect(await recorder.calls == 1)
    }

    @Test("Only one request is in flight at a time and a completed request publishes the snapshot")
    func oneInFlightRequest() async {
        let recorder = FetchRecorder(
            snapshot: ANMRealtimeSnapshot(vehicles: [], stopUpdates: [:], fetchedAt: base)
        )
        await recorder.setHold(true)
        let coordinator = RealtimeCoordinator(interval: 15) {
            try await recorder.fetch()
        }
        var finishes = 0
        var rerankCalls = 0

        let first = coordinator.pollIfNeeded(
            now: base,
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in
                rerankCalls += 1
                return 42
            },
            onFinish: { _ in finishes += 1 }
        )
        #expect(first)
        #expect(coordinator.isFetching)
        #expect(await waitUntil { await recorder.calls == 1 })

        let duplicate = coordinator.pollIfNeeded(
            now: base.addingTimeInterval(20),
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in
                rerankCalls += 1
                return 42
            },
            onFinish: { _ in finishes += 1 }
        )
        #expect(!duplicate)
        #expect(await recorder.calls == 1)

        await recorder.releaseAll()
        #expect(await waitUntil { finishes == 1 })
        #expect(coordinator.snapshot?.fetchedAt == base)
        #expect(!coordinator.isFetching)
        #expect(!coordinator.lastError)
        #expect(rerankCalls == 1)
    }

    @Test("Rerank callback fires only when the rerank key changes between polls")
    func rerankOnlyOnKeyChange() async {
        let recorder = FetchRecorder(
            snapshot: ANMRealtimeSnapshot(vehicles: [], stopUpdates: [:], fetchedAt: base)
        )
        let coordinator = RealtimeCoordinator(interval: 15) {
            try await recorder.fetch()
        }
        let keys: [Int] = [7, 7, 8, 8, 9]
        var changedFlags: [Bool] = []
        var finishes = 0

        for poll in 0..<keys.count {
            _ = coordinator.pollIfNeeded(
                now: base.addingTimeInterval(TimeInterval(poll * 15)),
                isSceneActive: true,
                isRiding: false,
                rerankKey: { _ in keys[poll] },
                onFinish: { outcome in
                    if case .snapshot(_, let changed) = outcome {
                        changedFlags.append(changed)
                    }
                    finishes += 1
                }
            )
            #expect(await waitUntil { finishes == poll + 1 })
        }

        #expect(changedFlags == [true, false, true, false, true])
    }

    @Test("Failure marks the error, keeps the last snapshot and allows a later retry")
    func failureKeepsSnapshotAndRetries() async {
        let recorder = FetchRecorder(
            snapshot: ANMRealtimeSnapshot(vehicles: [], stopUpdates: [:], fetchedAt: base)
        )
        let coordinator = RealtimeCoordinator(interval: 15) {
            try await recorder.fetch()
        }
        var finishes: [RealtimePollOutcome] = []

        _ = coordinator.pollIfNeeded(
            now: base,
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { finishes.append($0) }
        )
        #expect(await waitUntil { finishes.count == 1 })

        await recorder.setFail(true)
        _ = coordinator.pollIfNeeded(
            now: base.addingTimeInterval(15),
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { finishes.append($0) }
        )
        #expect(await waitUntil { finishes.count == 2 })
        #expect(coordinator.lastError)
        #expect(coordinator.snapshot != nil)
        if case .failure = finishes[1] {
            // Expected.
        } else {
            Issue.record("Expected failure outcome")
        }

        await recorder.setFail(false)
        _ = coordinator.pollIfNeeded(
            now: base.addingTimeInterval(30),
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { finishes.append($0) }
        )
        #expect(await waitUntil { finishes.count == 3 })
        #expect(!coordinator.lastError)
    }

    @Test("Reset clears cached feed state and forced attempt resets the interval clock")
    func resetAndForcedAttempt() async {
        let recorder = FetchRecorder(
            snapshot: ANMRealtimeSnapshot(vehicles: [], stopUpdates: [:], fetchedAt: base)
        )
        let coordinator = RealtimeCoordinator(interval: 15) {
            try await recorder.fetch()
        }
        var finishes = 0
        _ = coordinator.pollIfNeeded(
            now: base,
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { _ in finishes += 1 }
        )
        #expect(await waitUntil { finishes == 1 })
        #expect(coordinator.snapshot != nil)

        coordinator.resetAttempt()
        _ = coordinator.pollIfNeeded(
            now: base.addingTimeInterval(1),
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { _ in finishes += 1 }
        )
        #expect(await waitUntil { finishes == 2 })

        coordinator.reset()
        #expect(coordinator.snapshot == nil)
        #expect(coordinator.lastAttempt == nil)
        #expect(!coordinator.isFetching)
        #expect(!coordinator.lastError)
    }
}

@Suite("Trip coordinator")
@MainActor
struct TripCoordinatorTests {
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    private func plan(
        legID: String = "ride-1",
        journeyID: String = "trip-1",
        kind: TripNotificationKind = .leave,
        body: String = "Walk 5 min to Origin.",
        fireDate: Date
    ) -> TripNotificationPlan {
        TripNotificationPlan(
            identifier: TripNotificationPlanner.identifier(for: legID),
            journeyID: journeyID,
            legID: legID,
            legIndex: 0,
            legCount: 1,
            kind: kind,
            title: "Reminder",
            body: body,
            fireDate: fireDate,
            isRealtime: true
        )
    }

    private func state(
        phase: TripPhase = .waitingAtStop,
        minutes: Int = 8,
        message: String = "Bus in 8 min"
    ) -> TripActivityAttributes.ContentState {
        TripActivityAttributes.ContentState(
            phase: phase,
            routeShortName: "R5",
            headsign: "Ospedale",
            lineColorHex: "FF0000",
            boardingStopName: "Piazza",
            alightingStopName: "Ospedale",
            departure: base.addingTimeInterval(480),
            arrival: base.addingTimeInterval(1200),
            updatedAt: base,
            minutesToDeparture: minutes,
            stopsAway: nil,
            stopsRemaining: nil,
            isRealtime: true,
            message: message,
            legIndex: 0,
            legCount: 1
        )
    }

    private func payload(state: TripActivityAttributes.ContentState) -> TripActivityPayload {
        TripActivityPayload(
            attributes: TripActivityAttributes(
                journeyID: "trip-1",
                originName: "Your location",
                destinationName: "Ospedale"
            ),
            state: state,
            staleDate: base.addingTimeInterval(900)
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "TripCoordinatorTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeCoordinator(
        center: TestReminderCenter = TestReminderCenter(),
        sink: TestLiveActivitySink = TestLiveActivitySink(),
        defaults: UserDefaults? = nil,
        remindersEnabled: Bool? = nil
    ) -> (TripCoordinator, TestReminderCenter, TestLiveActivitySink) {
        let coordinator = TripCoordinator(
            reminders: TripReminderScheduler(center: center),
            liveActivity: sink,
            watchSession: PhoneWatchSession(),
            defaults: defaults ?? makeDefaults(),
            remindersEnabled: remindersEnabled
        )
        return (coordinator, center, sink)
    }

    @Test("Reminders default on, honour saved off, and the Settings toggle persists without prompting")
    func remindersSetting() async {
        let defaults = makeDefaults()
        let (defaultCoordinator, center, _) = makeCoordinator(defaults: defaults)
        #expect(defaultCoordinator.remindersEnabled)
        #expect(center.authorizationRequests == 0)

        defaults.set(false, forKey: StorageKey.tripRemindersEnabled)
        let (savedCoordinator, savedCenter, _) = makeCoordinator(defaults: defaults)
        #expect(!savedCoordinator.remindersEnabled)
        #expect(await savedCoordinator.requestAuthorizationIfNeeded() == false)
        #expect(savedCenter.authorizationRequests == 0)

        savedCoordinator.setRemindersEnabled(true)
        #expect(savedCoordinator.remindersEnabled)
        #expect(defaults.bool(forKey: StorageKey.tripRemindersEnabled))
    }

    @Test("Permission is requested only on demand; no reminders are kept until granted")
    func authorizationGate() async {
        let (coordinator, center, _) = makeCoordinator()
        let upcoming = plan(fireDate: base.addingTimeInterval(300))

        coordinator.reconcileReminders(plans: [upcoming], now: base)
        #expect(center.added.isEmpty)

        center.granted = false
        #expect(await coordinator.requestAuthorizationIfNeeded() == false)
        #expect(center.authorizationRequests == 1)
        coordinator.reconcileReminders(plans: [upcoming], now: base)
        #expect(center.added.isEmpty)

        center.granted = true
        #expect(await coordinator.requestAuthorizationIfNeeded() == true)
        #expect(center.authorizationRequests == 2)
        coordinator.reconcileReminders(plans: [upcoming], now: base)
        #expect(center.added.count == 1)
        #expect(center.pendingIDs == ["howtogo.leg.ride-1"])
    }

    @Test("Twenty changing-ETA polls schedule one request per leg, time-sensitive only for arriving, and trip end cancels all")
    func reminderLifecycle() async {
        let (coordinator, center, _) = makeCoordinator()
        _ = await coordinator.requestAuthorizationIfNeeded()
        let start = base.addingTimeInterval(600)
        let arriving = plan(legID: "ride-2", kind: .arriving, fireDate: base.addingTimeInterval(1200))

        for poll in 0..<20 {
            let moved = start.addingTimeInterval(TimeInterval(poll * 5))
            coordinator.reconcileReminders(
                plans: [
                    plan(body: "Bus in \(15 - poll / 2) min", fireDate: moved),
                    arriving
                ],
                now: base.addingTimeInterval(TimeInterval(poll * 15))
            )
        }

        #expect(center.added.count == 2)
        #expect(center.pendingIDs == ["howtogo.leg.ride-1", "howtogo.leg.ride-2"])
        let leaving = center.added.first { $0.kind == .leave }
        let arrivingRequest = center.added.first { $0.kind == .arriving }
        #expect(leaving?.interruption == .active)
        #expect(leaving?.playsSound == false)
        #expect(arrivingRequest?.interruption == .timeSensitive)
        #expect(arrivingRequest?.playsSound == true)
        #expect(center.added.allSatisfy { $0.threadIdentifier == "howtogo.trip.trip-1" })

        coordinator.cancelReminders()
        #expect(center.pendingIDs.isEmpty)
        #expect(center.deliveredIDs.isEmpty)
    }

    @Test("Switching reminders off cancels scheduled reminders, arrival plans do not re-add reminders")
    func disabledAndArrivalCancel() async {
        let (coordinator, center, _) = makeCoordinator()
        _ = await coordinator.requestAuthorizationIfNeeded()
        coordinator.reconcileReminders(
            plans: [plan(fireDate: base.addingTimeInterval(300))],
            now: base
        )
        #expect(center.pendingIDs.count == 1)

        coordinator.setRemindersEnabled(false)
        coordinator.reconcileReminders(
            plans: [plan(fireDate: base.addingTimeInterval(300))],
            now: base
        )
        #expect(center.pendingIDs.isEmpty)
        #expect(center.added.count == 1)

        coordinator.setRemindersEnabled(true)
        coordinator.reconcileReminders(plans: [], now: base)
        #expect(center.pendingIDs.isEmpty)
    }

    @Test("Live Activity starts once, throttles unchanged updates to 15 seconds, updates meaningful changes immediately and ends on trip end")
    func liveActivityThrottle() {
        let (coordinator, _, sink) = makeCoordinator()
        let first = state(minutes: 8, message: "Bus in 8 min")
        let sameWithinWindow = state(minutes: 8, message: "Bus in 8 min")
        let changed = state(phase: .onBoard, minutes: 0, message: "On board")
        let staleUpdate = state(minutes: 9, message: "Bus in 9 min")

        #expect(coordinator.updateLiveActivity(payload: payload(state: first), at: base) == false)
        #expect(sink.starts == 1)
        #expect(sink.updates == 0)
        #expect(sink.isActive)

        // Unchanged state 5 seconds later is throttled.
        #expect(coordinator.updateLiveActivity(payload: payload(state: sameWithinWindow), at: base.addingTimeInterval(5)) == false)
        #expect(sink.updates == 0)

        // Meaningful phase change updates immediately.
        #expect(coordinator.updateLiveActivity(payload: payload(state: changed), at: base.addingTimeInterval(6)) == false)
        #expect(sink.updates == 1)

        // Unchanged within 15 seconds is still throttled.
        #expect(coordinator.updateLiveActivity(payload: payload(state: changed), at: base.addingTimeInterval(10)) == false)
        #expect(sink.updates == 1)

        // Non-meaningful change after 15 seconds updates.
        #expect(coordinator.updateLiveActivity(payload: payload(state: staleUpdate), at: base.addingTimeInterval(21)) == false)
        #expect(sink.updates == 2)

        // Arrival finishes the activity with the final arrived content, a
        // stale date and a timed dismissal, and reports that background
        // location can stop. Progress alone never bypasses the throttle.
        let almostArrived = state(
            phase: .finalWalk,
            minutes: 0,
            message: "Walk 1 min to Destinazione"
        )
        var walked = almostArrived
        walked.progress = 0.98
        #expect(coordinator.updateLiveActivity(payload: payload(state: walked), at: base.addingTimeInterval(22)) == false)
        #expect(sink.updates == 3)
        #expect(sink.lastState?.progress == 0.98)

        let arrivedAt = base.addingTimeInterval(23)
        let arrived = state(phase: .arrived, minutes: 0, message: "Arrived")
        #expect(coordinator.updateLiveActivity(payload: payload(state: arrived), at: arrivedAt) == true)
        #expect(sink.finishes == 1)
        #expect(sink.updates == 3)
        #expect(sink.lastState?.phase == .arrived)
        #expect(sink.lastStaleDate == payload(state: arrived).staleDate)
        #expect(sink.lastDismissAt == arrivedAt.addingTimeInterval(TripCoordinator.arrivedDismissalDelay))
        #expect(!sink.isActive)

        // Arrival is terminal: repeating the arrived payload never restarts
        // or finishes a second activity.
        #expect(coordinator.updateLiveActivity(payload: payload(state: arrived), at: base.addingTimeInterval(24)) == true)
        #expect(sink.finishes == 1)
        #expect(sink.starts == 1)

        coordinator.endLiveActivity()
        #expect(sink.ends == 0)
        #expect(!sink.isActive)
        #expect(coordinator.lastLiveActivityState == nil)
    }

    @Test("A non-arrived payload starts again after a previous arrived trip ended")
    func newTripStartsAfterArrival() {
        let (coordinator, _, sink) = makeCoordinator()
        let arrived = state(phase: .arrived, minutes: 0, message: "Arrived")
        #expect(coordinator.updateLiveActivity(payload: payload(state: arrived), at: base) == true)
        #expect(sink.finishes == 0)
        #expect(sink.starts == 0)

        let fresh = state(minutes: 6, message: "Bus in 6 min")
        #expect(coordinator.updateLiveActivity(payload: payload(state: fresh), at: base.addingTimeInterval(5)) == false)
        #expect(sink.starts == 1)
        #expect(sink.isActive)
        #expect(sink.finishes == 0)
    }

    @Test("Clearing the trip payload ends an active Live Activity without double-ending")
    func clearingPayloadEndsActivity() {
        let (coordinator, _, sink) = makeCoordinator()
        #expect(coordinator.updateLiveActivity(payload: payload(state: state()), at: base) == false)
        #expect(sink.isActive)

        #expect(coordinator.updateLiveActivity(payload: nil, at: base.addingTimeInterval(1)) == false)
        #expect(sink.ends == 1)
        #expect(!sink.isActive)

        #expect(coordinator.updateLiveActivity(payload: nil, at: base.addingTimeInterval(2)) == false)
        #expect(sink.ends == 1)
    }
}
