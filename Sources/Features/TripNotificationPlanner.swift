import Foundation

/// One local reminder for one upcoming ride leg. Scheduled lines (metro, rail,
/// tram, funicular, EAV, Trenitalia) say “scheduled” so a notification never
/// pretends a live vehicle exists; live ANM buses can use the measured ETA.
struct TripNotificationPlan: Equatable, Sendable {
    let identifier: String
    let legID: String
    /// 0-based ride-leg index; the UI/copy uses `legIndex + 1`.
    let legIndex: Int
    let legCount: Int
    let title: String
    let body: String
    let fireDate: Date
    let isRealtime: Bool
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
                .flatMap { store.stop(at: $0)?.name } ?? "the stop"
            let live = liveETA[leg.id]
            let scheduledDeparture = leg.departure ?? journey.departure
            let effectiveDeparture = live?.expected ?? scheduledDeparture
            let walkMinutes = TripActivityBuilder.walkMinutesBefore(leg, in: journey)
            let leaveDate = effectiveDeparture.addingTimeInterval(
                TimeInterval(-walkMinutes * 60)
            )

            // Already waiting: remind immediately. Otherwise remind at the
            // leave time, or immediately if that time has already passed.
            let fireDate = phase == .waitingAtStop
                ? now.addingTimeInterval(5)
                : max(now.addingTimeInterval(5), leaveDate)

            let title: String
            let body: String
            if phase == .waitingAtStop {
                title = "\(routeName) arriving"
                if let live, live.isRealtime {
                    body = "\(routeName) reaches \(boardingStop) in \(max(0, live.minutes)) min."
                } else {
                    body = "\(routeName) is scheduled at \(boardingStop) at \(timeText(effectiveDeparture))."
                }
            } else if phase == .walkingToStop || phase == .transferWalk {
                title = "Time to leave"
                if walkMinutes > 0 {
                    body = "Walk \(walkMinutes) min to \(boardingStop) for \(routeName) at \(timeText(effectiveDeparture))\(live?.isRealtime == true ? "" : " (scheduled)")."
                } else {
                    body = "Head to \(boardingStop) for \(routeName) at \(timeText(effectiveDeparture))\(live?.isRealtime == true ? "" : " (scheduled)")."
                }
            } else {
                title = "Next leg: \(routeName)"
                if isCurrent {
                    body = "Board \(routeName) at \(boardingStop) at \(timeText(effectiveDeparture))\(live?.isRealtime == true ? "" : " (scheduled)")."
                } else {
                    body = "Leg \(index + 1) of \(journey.rideLegs.count): board \(routeName) at \(boardingStop) at \(timeText(effectiveDeparture))\(live?.isRealtime == true ? "" : " (scheduled)")."
                }
            }

            result.append(TripNotificationPlan(
                identifier: identifier(for: leg.id),
                legID: leg.id,
                legIndex: index,
                legCount: journey.rideLegs.count,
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
