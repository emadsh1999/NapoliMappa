import Foundation

/// The meaningful event a reminder represents. Arriving is the only kind
/// allowed to be time-sensitive and to play a sound; leave and next-leg
/// reminders are informational.
enum TripNotificationKind: String, Equatable, Sendable {
    case leave
    case arriving
    case nextLeg
    /// A one-shot quiet alert for a navigation event (at the stop, on board,
    /// get off next, missed bus, off route, arrived). Never time-sensitive and
    /// never plays a sound.
    case navigationEvent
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

    // MARK: Navigation event alerts

    /// Quiet one-shot local alerts for major navigation events, derived from
    /// the pure `TripNavigator` state so repeated refresh ticks produce the
    /// same stable identifiers and never duplicate a banner. All are active
    /// interruption level with no sound and no spoken audio.
    static func eventPlans(
        for journey: TransitJourney,
        state: TripNavigator,
        store: TransitStore,
        destinationName: String,
        now: Date
    ) -> [TripNotificationPlan] {
        guard !journey.rideLegs.isEmpty else { return [] }
        let rideIndex = min(max(state.rideIndex, 0), journey.rideLegs.count - 1)
        let ride = journey.rideLegs[rideIndex]
        let boardingStop = ride.boardingStopIndex
            .flatMap { store.stop(at: $0)?.name } ?? String(localized: "the stop")
        let alightingStop = ride.alightingStopIndex
            .flatMap { store.stop(at: $0)?.name } ?? String(localized: "your stop")
        let routeName = ride.routeShortName ?? String(localized: "the line")
        let fireDate = now.addingTimeInterval(2)

        func makePlan(
            key: String,
            legID: String,
            title: String,
            body: String
        ) -> TripNotificationPlan {
            TripNotificationPlan(
                identifier: "howtogo.event.\(journey.id).\(key)",
                journeyID: journey.id,
                legID: legID,
                legIndex: rideIndex,
                legCount: journey.rideLegs.count,
                kind: .navigationEvent,
                title: title,
                body: body,
                fireDate: fireDate,
                isRealtime: false
            )
        }

        var plans: [TripNotificationPlan] = []

        switch state.phase {
        case .waitingAtStop:
            if let offer = state.missedBus {
                let body: String
                if let next = offer.nextDeparture, let minutes = offer.minutesUntilNext {
                    body = String(
                        format: String(localized: "Next departure at %@ (%lld min)"),
                        timeText(next), minutes
                    )
                } else {
                    body = String(localized: "No more departures today")
                }
                plans.append(makePlan(
                    key: "missed-bus-\(offer.rideLegID)",
                    legID: ride.id,
                    title: String(
                        format: String(localized: "You missed %@"),
                        offer.routeShortName
                    ),
                    body: body
                ))
            } else {
                let scheduledDeparture = ride.departure ?? journey.departure
                let departure = scheduledDeparture.addingTimeInterval(state.rideDelay)
                plans.append(makePlan(
                    key: "at-stop-\(rideIndex)",
                    legID: ride.id,
                    title: String(
                        format: String(localized: "You're at %@"),
                        boardingStop
                    ),
                    body: String(
                        format: String(localized: "%@ leaves at %@"),
                        routeName, timeText(departure)
                    )
                ))
            }

        case .onBoard:
            plans.append(makePlan(
                key: "on-board-\(rideIndex)",
                legID: ride.id,
                title: String(
                    format: String(localized: "On board %@"),
                    routeName
                ),
                body: String(
                    format: String(localized: "Get off at %@"),
                    alightingStop
                )
            ))
            if state.didAlertNextStop {
                let body: String
                if state.stopsRemaining == 0 {
                    body = String(
                        format: String(localized: "You're at %@ — get off here"),
                        alightingStop
                    )
                } else {
                    body = String(
                        format: String(localized: "Next stop: %@"),
                        alightingStop
                    )
                }
                plans.append(makePlan(
                    key: "next-stop-\(rideIndex)",
                    legID: ride.id,
                    title: String(localized: "Get off at the next stop"),
                    body: body
                ))
            }

        case .walkingToStop, .transferWalk, .finalWalk:
            if state.isOffRoute {
                let destination = state.phase == .finalWalk ? destinationName : boardingStop
                plans.append(makePlan(
                    key: "off-route-\(state.walkLegID ?? "walk")",
                    legID: ride.id,
                    title: String(localized: "Off route"),
                    body: String(
                        format: String(localized: "Finding a new walking route to %@"),
                        destination
                    )
                ))
            }

        case .arrived:
            plans.append(makePlan(
                key: "arrived",
                legID: ride.id,
                title: String(localized: "You have arrived"),
                body: String(
                    format: String(localized: "Arrived at %@"),
                    destinationName
                )
            ))
        }

        return plans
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
