import Foundation

/// Builds the Live Activity payload from a planned journey. Pure and
/// testable; the ActivityKit wrapper only starts/updates/ends the activity.
enum TripActivityBuilder {
    static func focusedRide(
        for journey: TransitJourney,
        store: TransitStore
    ) -> TransitJourneyLeg? {
        journey.rideLegs.first { LiveCapability.supports($0, store: store) }
    }

    /// Returns nil for a journey without a live ANM bus leg, so a metro,
    /// funicular, EAV or Trenitalia trip can never start a Live Activity.
    static func attributes(
        for journey: TransitJourney,
        ride: TransitJourneyLeg? = nil,
        store: TransitStore,
        originName: String,
        destinationName: String
    ) -> TripActivityAttributes? {
        let ride = ride ?? focusedRide(for: journey, store: store)
        guard let ride, LiveCapability.supports(ride, store: store) else { return nil }
        return TripActivityAttributes(
            journeyID: journey.id,
            originName: originName,
            destinationName: destinationName
        )
    }

    static func state(
        for journey: TransitJourney,
        ride: TransitJourneyLeg,
        store: TransitStore,
        live: LiveBusArrival?,
        stopsRemaining: Int?,
        destinationName: String,
        at now: Date
    ) -> TripActivityAttributes.ContentState? {
        guard let routeIndex = ride.routeIndex,
              let route = store.route(at: routeIndex) else { return nil }

        let phase = phase(for: journey, at: now)
        let departure = ride.departure ?? journey.departure
        let arrival = ride.arrival ?? journey.arrival
        let boardingStop = ride.boardingStopIndex.flatMap { store.stop(at: $0)?.name } ?? "the stop"
        let alightingStop = ride.alightingStopIndex.flatMap { store.stop(at: $0)?.name } ?? "your stop"
        let minutes = max(0, Int(ceil(departure.timeIntervalSince(now) / 60)))
        let message: String

        switch phase {
        case .walking:
            if let rideArrival = ride.arrival, now >= rideArrival {
                message = "Walk to \(destinationName)"
            } else {
                message = "Walk to \(boardingStop)"
            }
        case .waiting:
            if let live {
                message = "\(live.routeShortName) in \(max(0, live.minutes)) min at \(boardingStop)"
            } else {
                message = "\(route.shortName) at \(boardingStop) in \(minutes) min"
            }
        case .onBoard:
            if let stopsRemaining {
                message = stopsRemaining == 0
                    ? "Get off at \(alightingStop)"
                    : "Get off in \(stopsRemaining) stop\(stopsRemaining == 1 ? "" : "s")"
            } else {
                message = "Get off at \(alightingStop)"
            }
        case .arrived:
            message = "You have arrived at \(destinationName)"
        }

        return TripActivityAttributes.ContentState(
            phase: phase,
            routeShortName: route.shortName,
            headsign: ride.headsign ?? route.longName,
            lineColorHex: route.colorHex,
            boardingStopName: boardingStop,
            alightingStopName: alightingStop,
            departure: departure,
            arrival: arrival,
            updatedAt: now,
            minutesToDeparture: minutes,
            stopsAway: live?.stopsAway,
            stopsRemaining: stopsRemaining,
            isRealtime: live?.isRealtime ?? false,
            message: message
        )
    }

    static func phase(for journey: TransitJourney, at now: Date) -> TripPhase {
        guard let rideIndex = journey.legs.firstIndex(where: { $0.kind == .ride }),
              let ride = journey.legs[safe: rideIndex] else { return .walking }

        if now >= journey.arrival { return .arrived }
        if let rideArrival = ride.arrival, now >= rideArrival {
            let hasWalkAfter = journey.legs[(rideIndex + 1)...].contains { $0.kind == .walk }
            return hasWalkAfter ? .walking : .arrived
        }
        if let departure = ride.departure, now >= departure { return .onBoard }

        let walkBefore = journey.legs[..<rideIndex]
            .filter { $0.kind == .walk }
            .reduce(0) { $0 + $1.minutes }
        let walkingUntil = journey.departure.addingTimeInterval(TimeInterval(walkBefore * 60))
        return now < walkingUntil ? .walking : .waiting
    }

    /// Gives the system a timestamp after which the activity is visibly old,
    /// even if the app was suspended and could not update it.
    static func staleDate(for journey: TransitJourney, now: Date) -> Date {
        max(now.addingTimeInterval(120), journey.arrival.addingTimeInterval(600))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
