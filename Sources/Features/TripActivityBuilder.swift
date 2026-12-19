import Foundation

/// Builds the Live Activity payload from the followed journey's *current* leg.
/// Pure and testable; the ActivityKit wrapper only starts/updates/ends the
/// activity. Every mode can start an activity: the state says whether the
/// current leg has live data or is running on its scheduled timetable.
enum TripActivityBuilder {
    /// The ride leg selected by `TripProgress`. Falls back to the first ride
    /// when progress is unavailable or the journey was replaced.
    static func currentRide(
        for journey: TransitJourney,
        progress: TripProgress?
    ) -> TransitJourneyLeg? {
        let rides = journey.rideLegs
        guard !rides.isEmpty else { return nil }
        let index = min(max(progress?.rideIndex ?? 0, 0), rides.count - 1)
        return rides[index]
    }

    /// Returns nil only for a journey without a ride leg. A metro, rail, tram,
    /// funicular, EAV or Trenitalia trip is allowed and is marked scheduled
    /// unless its current leg has a live ETA.
    static func attributes(
        for journey: TransitJourney,
        store: TransitStore,
        originName: String,
        destinationName: String
    ) -> TripActivityAttributes? {
        guard LiveCapability.supportsTripActivity(journey) else { return nil }
        return TripActivityAttributes(
            journeyID: journey.id,
            originName: originName,
            destinationName: destinationName
        )
    }

    static func state(
        for journey: TransitJourney,
        progress: TripProgress,
        store: TransitStore,
        live: LiveBusArrival?,
        stopsRemaining: Int?,
        destinationName: String,
        at now: Date,
        navigation: TripNavigationInstruction? = nil
    ) -> TripActivityAttributes.ContentState? {
        guard let ride = currentRide(for: journey, progress: progress),
              let routeIndex = ride.routeIndex,
              let route = store.route(at: routeIndex) else { return nil }

        let phase = TripPhase(progress.phase)
        let scheduledDeparture = ride.departure ?? journey.departure
        let scheduledArrival = ride.arrival ?? journey.arrival
        let departure = scheduledDeparture.addingTimeInterval(progress.rideDelay)
        let arrival = navigation?.arrival ?? scheduledArrival.addingTimeInterval(progress.rideDelay)
        let boardingStop = ride.boardingStopIndex.flatMap { store.stop(at: $0)?.name } ?? "the stop"
        let alightingStop = ride.alightingStopIndex.flatMap { store.stop(at: $0)?.name } ?? "your stop"
        let walkMinutes = walkMinutesBefore(ride, in: journey)
        let egressMinutes = walkMinutesAfter(ride, in: journey)
        let isRealtime = live?.isRealtime == true
        let minutesToDeparture = phase == .onBoard || phase == .arrived || phase == .finalWalk
            ? 0
            : max(0, Int(ceil(departure.timeIntervalSince(now) / 60)))

        let message: String
        if let navigation {
            message = navigation.primary
        } else {
            switch phase {
            case .walkingToStop:
                message = walkMinutes > 0
                    ? "Walk \(walkMinutes) min to \(boardingStop)"
                    : "Head to \(boardingStop)"
            case .transferWalk:
                message = walkMinutes > 0
                    ? "Transfer: walk \(walkMinutes) min to \(boardingStop)"
                    : "Transfer to \(boardingStop)"
            case .waitingAtStop:
                if let live, live.isRealtime {
                    message = "\(live.routeShortName) in \(max(0, live.minutes)) min at \(boardingStop)"
                } else {
                    message = "\(route.shortName) at \(boardingStop) · \(timeText(departure)) scheduled"
                }
            case .onBoard:
                if let stopsRemaining {
                    message = stopsRemaining == 0
                        ? "Get off at \(alightingStop)"
                        : "Get off in \(stopsRemaining) stop\(stopsRemaining == 1 ? "" : "s")"
                } else {
                    message = "Get off at \(alightingStop)"
                }
            case .finalWalk:
                message = egressMinutes > 0
                    ? "Walk \(egressMinutes) min to \(destinationName)"
                    : "Walk to \(destinationName)"
            case .arrived:
                message = "You have arrived at \(destinationName)"
            }
        }

        // The big countdown counts down to the next departure while walking
        // or waiting, and to arrival while on board or on the final walk.
        let countdown: Date?
        if phase == .arrived {
            countdown = nil
        } else {
            let target = phase.countsDownToArrival ? arrival : departure
            countdown = max(target, now.addingTimeInterval(1))
        }

        // Fallback whole-trip progress for callers that do not supply the
        // pure navigator instruction (old tests / watch-style previews).
        let total = journey.arrival.timeIntervalSince(journey.departure)
        let fallbackProgress = total > 0
            ? min(max(now.timeIntervalSince(journey.departure) / total, 0), 1)
            : 0
        let progressValue = navigation?.progress ?? (phase == .arrived ? 1 : fallbackProgress)

        return TripActivityAttributes.ContentState(
            phase: phase,
            routeShortName: ride.routeShortName ?? route.shortName,
            headsign: ride.headsign ?? route.longName,
            lineColorHex: route.colorHex,
            boardingStopName: boardingStop,
            alightingStopName: alightingStop,
            departure: departure,
            arrival: arrival,
            updatedAt: now,
            minutesToDeparture: minutesToDeparture,
            stopsAway: isRealtime ? live?.stopsAway : nil,
            stopsRemaining: stopsRemaining,
            isRealtime: isRealtime,
            message: message,
            legIndex: min(max(progress.rideIndex, 0), journey.rideLegs.count - 1) + 1,
            legCount: journey.rideLegs.count,
            nextStep: navigation?.next,
            progress: progressValue,
            countdown: countdown,
            modeSymbol: navigation?.symbol ?? phase.symbol
        )
    }

    /// Gives the system a timestamp after which the activity is visibly old,
    /// even if the app was suspended and could not update it.
    static func staleDate(for journey: TransitJourney, now: Date) -> Date {
        max(now.addingTimeInterval(120), journey.arrival.addingTimeInterval(600))
    }

    /// Walking minutes immediately after this ride: a transfer walk to the
    /// next ride, or the egress walk to the destination for the final ride.
    static func walkMinutesAfter(
        _ leg: TransitJourneyLeg,
        in journey: TransitJourney
    ) -> Int {
        guard let index = journey.legs.firstIndex(where: { $0.id == leg.id }) else {
            return 0
        }
        var cursor = index + 1
        var minutes = 0
        while cursor < journey.legs.count, journey.legs[cursor].kind == .walk {
            minutes += journey.legs[cursor].minutes
            cursor += 1
        }
        return minutes
    }

    /// Walking minutes immediately before this ride: the access walk for the
    /// first leg and the transfer walk for a later one.
    static func walkMinutesBefore(
        _ leg: TransitJourneyLeg,
        in journey: TransitJourney
    ) -> Int {
        guard let index = journey.legs.firstIndex(where: { $0.id == leg.id }) else {
            return 0
        }
        var cursor = index
        var minutes = 0
        while cursor > 0 {
            cursor -= 1
            let previous = journey.legs[cursor]
            guard previous.kind == .walk else { break }
            minutes += previous.minutes
        }
        return minutes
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

private extension TripPhase {
    init(_ phase: TripProgressPhase) {
        switch phase {
        case .walkingToStop: self = .walkingToStop
        case .waitingAtStop: self = .waitingAtStop
        case .onBoard: self = .onBoard
        case .transferWalk: self = .transferWalk
        case .finalWalk: self = .finalWalk
        case .arrived: self = .arrived
        }
    }
}
