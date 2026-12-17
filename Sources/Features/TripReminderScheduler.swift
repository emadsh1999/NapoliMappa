import Foundation
import UserNotifications

/// How a reminder may break through Focus. Only a “vehicle arriving” reminder
/// is time-sensitive; informational leave/next-leg reminders stay active.
enum TripReminderInterruption: String, Equatable, Sendable {
    case active
    case timeSensitive
}

/// A plain-value request handed to the notification centre. Keeping the
/// request free of `UNNotificationContent` lets tests inspect every field and
/// lets `TripReminderScheduler` be exercised with an injected clock.
struct TripReminderRequest: Equatable, Sendable {
    let identifier: String
    let journeyID: String
    let legID: String
    let kind: TripNotificationKind
    let title: String
    let body: String
    let fireDate: Date
    let timeInterval: TimeInterval
    let interruption: TripReminderInterruption
    let playsSound: Bool
    let threadIdentifier: String
}

/// Narrow seam over `UNUserNotificationCenter` so the scheduler can be tested
/// with a fake centre that records every add/remove call.
@MainActor
protocol TripReminderCenter: AnyObject {
    func requestAuthorization() async -> Bool
    func add(_ request: TripReminderRequest)
    func removePending(ids: [String])
    func removeDelivered(ids: [String])
}

/// Production adapter. It never asks for permission by itself; AppModel calls
/// `requestAuthorization` only when the rider explicitly starts following a
/// trip.
@MainActor
final class SystemTripReminderCenter: TripReminderCenter {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func add(_ request: TripReminderRequest) {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.threadIdentifier = request.threadIdentifier
        content.interruptionLevel = request.interruption == .timeSensitive ? .timeSensitive : .active
        content.sound = request.playsSound ? .default : nil
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, request.timeInterval),
            repeats: false
        )
        center.add(UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: trigger
        ))
    }

    func removePending(ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func removeDelivered(ids: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}

/// Owns the per-leg reminder lifecycle. A reminder is registered once with a
/// stable identifier and fixed fire time. Polls that move a live ETA by less
/// than `shiftThreshold` (two minutes) are ignored completely; larger shifts
/// silently replace the pending request without touching delivered banners.
@MainActor
final class TripReminderScheduler {
    static let shiftThreshold: TimeInterval = 120
    static let legacyLeaveIdentifier = "howtogo.leave"
    nonisolated static let threadPrefix = "howtogo.trip."

    let center: TripReminderCenter
    let clock: () -> Date
    private(set) var scheduled: [String: TripReminderRequest] = [:]
    private var didCleanLegacy = false

    init(center: TripReminderCenter, clock: @escaping () -> Date = Date.init) {
        self.center = center
        self.clock = clock
    }

    func requestAuthorization() async -> Bool {
        await center.requestAuthorization()
    }

    func reconcile(plans: [TripNotificationPlan]) {
        reconcile(plans: plans, now: clock())
    }

    /// Drops reminders for legs that are no longer upcoming, adds one request
    /// per leg, and only replaces a pending request on a meaningful event
    /// change or an ETA shift greater than the threshold. Past-dated plans are
    /// never scheduled.
    func reconcile(plans: [TripNotificationPlan], now: Date) {
        let valid = plans.filter { $0.fireDate > now && !$0.identifier.isEmpty }
        let wanted = Set(valid.map(\.identifier))

        let removed = scheduled.keys.filter { !wanted.contains($0) }
        if !removed.isEmpty {
            center.removePending(ids: removed)
            for id in removed {
                scheduled.removeValue(forKey: id)
            }
        }

        for plan in valid {
            let request = makeRequest(plan, now: now)
            if let existing = scheduled[plan.identifier] {
                let shift = abs(plan.fireDate.timeIntervalSince(existing.fireDate))
                let meaningfulChange = existing.kind != plan.kind
                    || existing.journeyID != plan.journeyID
                if meaningfulChange {
                    // A new meaningful event (leave -> arriving, next leg,
                    // different trip) replaces the pending request once. An
                    // arriving reminder that already fired is never repeated.
                    if existing.kind == .arriving, plan.kind == .arriving {
                        continue
                    }
                    center.removePending(ids: [plan.identifier])
                    center.add(request)
                    scheduled[plan.identifier] = request
                    continue
                }
                // Silent pending-only update: only a still-pending request can
                // move, and only when the ETA shifted by more than two minutes.
                // A request whose fire time has passed has already delivered and
                // is never re-posted by a later poll.
                guard shift > Self.shiftThreshold, existing.fireDate > now else {
                    continue
                }
                center.removePending(ids: [plan.identifier])
                center.add(request)
                scheduled[plan.identifier] = request
            } else {
                center.add(request)
                scheduled[plan.identifier] = request
            }
        }
    }

    /// Cancels every pending and delivered reminder, for example when the
    /// trip ends, is cancelled, the selection resets or the journey changes.
    func cancelAll() {
        var ids = Array(scheduled.keys)
        if !didCleanLegacy {
            ids.append(Self.legacyLeaveIdentifier)
            didCleanLegacy = true
        }
        guard !ids.isEmpty else { return }
        center.removePending(ids: ids)
        center.removeDelivered(ids: ids)
        scheduled.removeAll()
    }

    private func makeRequest(_ plan: TripNotificationPlan, now: Date) -> TripReminderRequest {
        TripReminderRequest(
            identifier: plan.identifier,
            journeyID: plan.journeyID,
            legID: plan.legID,
            kind: plan.kind,
            title: plan.title,
            body: plan.body,
            fireDate: plan.fireDate,
            timeInterval: max(1, plan.fireDate.timeIntervalSince(now)),
            interruption: plan.interruption,
            playsSound: plan.playsSound,
            threadIdentifier: plan.threadIdentifier
        )
    }
}
