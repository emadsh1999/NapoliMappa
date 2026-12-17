import Testing
import Foundation
@testable import HowToGo

@MainActor
private final class FakeTripReminderCenter: TripReminderCenter {
    var authorizationRequests = 0
    var granted = true
    var added: [TripReminderRequest] = []
    var pendingIDs: Set<String> = []
    var deliveredIDs: Set<String> = []
    var removedPendingCalls: [[String]] = []
    var removedDeliveredCalls: [[String]] = []

    func requestAuthorization() async -> Bool {
        authorizationRequests += 1
        return granted
    }

    func add(_ request: TripReminderRequest) {
        added.append(request)
        pendingIDs.insert(request.identifier)
    }

    func removePending(ids: [String]) {
        removedPendingCalls.append(ids)
        for id in ids { pendingIDs.remove(id) }
    }

    func removeDelivered(ids: [String]) {
        removedDeliveredCalls.append(ids)
        for id in ids { deliveredIDs.remove(id) }
    }
}

@Suite("Trip reminder scheduling")
@MainActor
struct TripReminderSchedulerTests {
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    private func plan(
        legID: String = "ride-1",
        journeyID: String = "trip-1",
        legIndex: Int = 0,
        kind: TripNotificationKind = .leave,
        body: String = "Walk 5 min to Origin.",
        fireDate: Date
    ) -> TripNotificationPlan {
        TripNotificationPlan(
            identifier: TripNotificationPlanner.identifier(for: legID),
            journeyID: journeyID,
            legID: legID,
            legIndex: legIndex,
            legCount: 2,
            kind: kind,
            title: "Reminder",
            body: body,
            fireDate: fireDate,
            isRealtime: true
        )
    }

    @Test("One request per leg with stable identifier, fixed time, trip thread and quiet informational defaults")
    func oneRequestPerLeg() {
        let center = FakeTripReminderCenter()
        let scheduler = TripReminderScheduler(center: center)
        let first = plan(legID: "ride-1", legIndex: 0, kind: .leave, fireDate: base.addingTimeInterval(300))
        let second = plan(legID: "ride-2", legIndex: 1, kind: .nextLeg, fireDate: base.addingTimeInterval(600))
        let arriving = plan(legID: "ride-3", legIndex: 2, kind: .arriving, fireDate: base.addingTimeInterval(900))

        scheduler.reconcile(plans: [first, second, arriving], now: base)

        #expect(center.added.count == 3)
        #expect(center.added.map(\.identifier) == [
            "howtogo.leg.ride-1",
            "howtogo.leg.ride-2",
            "howtogo.leg.ride-3"
        ])
        #expect(center.added.allSatisfy { $0.threadIdentifier == "howtogo.trip.trip-1" })
        #expect(center.added[0].interruption == .active)
        #expect(center.added[0].playsSound == false)
        #expect(center.added[1].interruption == .active)
        #expect(center.added[1].playsSound == false)
        #expect(center.added[2].interruption == .timeSensitive)
        #expect(center.added[2].playsSound == true)
        #expect(center.added[0].timeInterval == 300)
        #expect(center.added[2].timeInterval == 900)
        #expect(center.authorizationRequests == 0, "scheduling must not prompt by itself")
    }

    @Test("Past-dated plans are never sent to the notification centre")
    func neverSchedulesPastFires() {
        let center = FakeTripReminderCenter()
        let scheduler = TripReminderScheduler(center: center)
        let past = plan(legID: "old", fireDate: base.addingTimeInterval(-1))
        let exactlyNow = plan(legID: "now", fireDate: base)

        scheduler.reconcile(plans: [past, exactlyNow], now: base)

        #expect(center.added.isEmpty)
        #expect(center.pendingIDs.isEmpty)
        #expect(scheduler.scheduled.isEmpty)
    }

    @Test("Twenty live-ETA polls with changing bodies and small fire-time drift never re-post a reminder")
    func twentyPollsNoDuplicates() {
        let center = FakeTripReminderCenter()
        let scheduler = TripReminderScheduler(center: center)
        let start = base.addingTimeInterval(600)

        for poll in 0..<20 {
            // ETA drifts by 5 seconds per poll (95 seconds total, under the
            // 2 minute window) and the body changes with the live minute.
            let moved = start.addingTimeInterval(TimeInterval(poll * 5))
            let changing = plan(
                body: "Bus reaches stop in \(20 - poll / 2) min.",
                fireDate: moved
            )
            scheduler.reconcile(plans: [changing], now: base.addingTimeInterval(TimeInterval(poll * 15)))
        }

        #expect(center.added.count == 1)
        #expect(center.pendingIDs == ["howtogo.leg.ride-1"])
        #expect(scheduler.scheduled["howtogo.leg.ride-1"]?.fireDate == start)
        #expect(center.removedPendingCalls.isEmpty)
    }

    @Test("ETA shift over two minutes silently replaces only the pending request")
    func largeShiftUpdatesPendingSilently() {
        let center = FakeTripReminderCenter()
        let scheduler = TripReminderScheduler(center: center)
        let start = base.addingTimeInterval(600)
        let original = plan(fireDate: start)
        scheduler.reconcile(plans: [original], now: base)
        center.deliveredIDs.insert(original.identifier)

        let shifted = plan(body: "Bus reaches stop in 19 min.", fireDate: start.addingTimeInterval(181))
        scheduler.reconcile(plans: [shifted], now: base.addingTimeInterval(30))

        #expect(center.added.count == 2)
        #expect(center.added.last?.identifier == original.identifier)
        #expect(center.added.last?.fireDate == shifted.fireDate)
        #expect(center.pendingIDs == [original.identifier])
        #expect(center.deliveredIDs == [original.identifier], "delivered notifications are not touched")
        #expect(center.removedDeliveredCalls.isEmpty)
        #expect(scheduler.scheduled[original.identifier]?.fireDate == shifted.fireDate)
    }

    @Test("An arriving reminder is sent once and is never re-posted by a later poll")
    func arrivingReminderSentOnce() {
        let center = FakeTripReminderCenter()
        let scheduler = TripReminderScheduler(center: center)
        let arriving = plan(kind: .arriving, fireDate: base.addingTimeInterval(5))
        scheduler.reconcile(plans: [arriving], now: base)
        #expect(center.added.count == 1)
        // Simulate the notification having fired and left the pending queue.
        center.pendingIDs.remove(arriving.identifier)

        // Ten minutes later the rider is still waiting. A new plan proposes a
        // fresh immediate fire; it must not produce a second banner.
        let later = base.addingTimeInterval(600)
        let stillWaiting = plan(kind: .arriving, fireDate: later.addingTimeInterval(5))
        scheduler.reconcile(plans: [stillWaiting], now: later)

        #expect(center.added.count == 1)
        #expect(center.pendingIDs.isEmpty)
    }

    @Test("Cancelling removes every pending and delivered reminder and clears scheduler state")
    func cancelAllClearsEverything() {
        let center = FakeTripReminderCenter()
        let scheduler = TripReminderScheduler(center: center)
        let first = plan(legID: "ride-1", fireDate: base.addingTimeInterval(300))
        let second = plan(legID: "ride-2", legIndex: 1, fireDate: base.addingTimeInterval(600))
        scheduler.reconcile(plans: [first, second], now: base)
        center.deliveredIDs.insert(first.identifier)
        center.deliveredIDs.insert(TripReminderScheduler.legacyLeaveIdentifier)

        scheduler.cancelAll()

        #expect(center.pendingIDs.isEmpty)
        #expect(center.deliveredIDs.isEmpty)
        #expect(scheduler.scheduled.isEmpty)
        #expect(center.removedDeliveredCalls.count == 1)

        // A second cancel with nothing scheduled is a no-op, not a recurring
        // notification-centre call on every refresh tick.
        let pendingCalls = center.removedPendingCalls.count
        scheduler.cancelAll()
        #expect(center.removedPendingCalls.count == pendingCalls)
    }

    @Test("A journey change replaces the old trip thread and identifier set")
    func journeyChangeReplacesThread() {
        let center = FakeTripReminderCenter()
        let scheduler = TripReminderScheduler(center: center)
        let old = plan(journeyID: "trip-old", fireDate: base.addingTimeInterval(300))
        scheduler.reconcile(plans: [old], now: base)

        let new = plan(legID: "new-leg", journeyID: "trip-new", fireDate: base.addingTimeInterval(420))
        scheduler.reconcile(plans: [new], now: base)

        #expect(center.pendingIDs == ["howtogo.leg.new-leg"])
        #expect(scheduler.scheduled["howtogo.leg.ride-1"] == nil)
        #expect(scheduler.scheduled["howtogo.leg.new-leg"]?.threadIdentifier == "howtogo.trip.trip-new")
        #expect(center.added.last?.threadIdentifier == "howtogo.trip.trip-new")
    }
}
