import Foundation

/// The meaningful event a reminder represents. Arriving is the only kind
/// allowed to be time-sensitive and to play a sound; leave and next-leg
/// reminders are informational.
enum TripNotificationKind: String, Equatable, Sendable {
    case leave
    case arriving
    case nextLeg
}

/// One local reminder for one upcoming ride leg. Scheduled lines (metro, rail,
/// tram, funicular, EAV, Trenitalia) say “scheduled” so a notification never
/// pretends a live vehicle exists; live ANM buses can use the measured ETA.
struct TripNotificationPlan: Equatable, Sendable {
    let identifier: String
    let journeyID: String
    let legID: String
    /// 0-based ride-leg index; the UI/copy uses `legIndex + 1`.
    let legIndex: Int
    let legCount: Int
    let kind: TripNotificationKind
    let title: String
    let body: String
    let fireDate: Date
    let isRealtime: Bool

    var interruption: TripReminderInterruption {
        kind == .arriving ? .timeSensitive : .active
    }

    var playsSound: Bool {
        kind == .arriving
    }

    var threadIdentifier: String {
        TripReminderScheduler.threadPrefix + journeyID
    }
}

/// Pure planner shared by the app (which turns plans into
/// `UNNotificationRequest`s) and the tests (which verify one reminder per
/// upcoming leg and the live/scheduled wording).
enum TripNotificationPlanner {
    static let identifierPrefix = "howtogo.leg."

    static func identifier(for legID: String) -> String {
        identifierPrefix + legID
    }

    static func plans(
        for journey: TransitJourney,
        progress: TripProgress?,
        store: TransitStore,
        liveETA: [String: LiveBusArrival] = [:],
        now: Date
    ) -> [TripNotificationPlan] {
        guard !journey.rideLegs.isEmpty else { return [] }
        if progress?.phase == .arrived { return [] }

        var result: [TripNotificationPlan] = []
        for (index, leg) in journey.rideLegs.enumerated() {
            if let progress {
                if index < progress.rideIndex { continue }
                if index == progress.rideIndex, progress.phase == .onBoard { continue }
            }

            guard let routeIndex = leg.routeIndex,
                  let route = store.route(at: routeIndex) else { continue }

            let isCurrent = progress?.rideIndex == index
            let phase = isCurrent ? progress?.phase : nil
            if phase == .arrived { continue }

            let routeName = leg.routeShortName ?? route.shortName
            let boardingStop = leg.boardingStopIndex
                .flatMap { store.stop(at: $0)?.name } ?? String(localized: "the stop")
            let live = liveETA[leg.id]
            let scheduledDeparture = leg.departure ?? journey.departure
            let effectiveDeparture = live?.expected ?? scheduledDeparture
            let walkMinutes = TripActivityBuilder.walkMinutesBefore(leg, in: journey)
            let leaveDate = effectiveDeparture.addingTimeInterval(
                TimeInterval(-walkMinutes * 60)
            )

            // Already waiting: remind immediately. Otherwise remind at the
            // leave time, or immediately if that time has already passed.
            // Anything before `now` is filtered by TripReminderScheduler and
            // never reaches the notification centre.
            let fireDate = phase == .waitingAtStop
                ? now.addingTimeInterval(5)
                : max(now.addingTimeInterval(5), leaveDate)
            let time = timeText(effectiveDeparture)
            let suffix = live?.isRealtime == true ? "" : String(localized: " (scheduled)")

            let kind: TripNotificationKind
            let title: String
            let body: String
            if phase == .waitingAtStop {
                kind = .arriving
                title = String(format: String(localized: "%@ arriving"), routeName)
                if let live, live.isRealtime {
                    body = String(
                        format: String(localized: "%@ reaches %@ in %lld min."),
                        routeName, boardingStop, max(0, live.minutes)
                    )
                } else {
                    body = String(
                        format: String(localized: "%@ is scheduled at %@ at %@."),
                        routeName, boardingStop, time
                    )
                }
            } else if phase == .walkingToStop || phase == .transferWalk {
                kind = .leave
                title = String(localized: "Time to leave")
                if walkMinutes > 0 {
                    body = String(
                        format: String(localized: "Walk %lld min to %@ for %@ at %@%@."),
                        walkMinutes, boardingStop, routeName, time, suffix
                    )
                } else {
                    body = String(
                        format: String(localized: "Head to %@ for %@ at %@%@."),
                        boardingStop, routeName, time, suffix
                    )
                }
            } else {
                kind = .nextLeg
                title = String(format: String(localized: "Next leg: %@"), routeName)
                if isCurrent {
                    body = String(
                        format: String(localized: "Board %@ at %@ at %@%@."),
                        routeName, boardingStop, time, suffix
                    )
                } else {
                    body = String(
                        format: String(localized: "Leg %lld of %lld: board %@ at %@ at %@%@."),
                        index + 1, journey.rideLegs.count, routeName, boardingStop, time, suffix
                    )
                }
            }

            result.append(TripNotificationPlan(
                identifier: identifier(for: leg.id),
                journeyID: journey.id,
                legID: leg.id,
                legIndex: index,
                legCount: journey.rideLegs.count,
                kind: kind,
                title: title,
                body: body,
                fireDate: fireDate,
                isRealtime: live?.isRealtime == true
            ))
        }
        return result
    }

    private static func timeText(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
