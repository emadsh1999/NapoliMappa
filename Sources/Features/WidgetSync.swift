import Foundation
import CoreLocation

/// Chooses which saved place is the rider's favourite stop and reads the next
/// scheduled departures from the bundled timetable. Pure and synchronous: the
/// app calls it when publishing the App Group payload, never the widget.
enum WidgetDeparturePlanner {
    struct Favourite: Equatable, Sendable {
        let place: SavedPlace
        let stop: Stop
        let stopIndex: Int
    }

    /// The first saved place that is a transit stop (has a GTFS `stopID` that
    /// exists in the bundled store).
    static func favouriteStop(in places: [SavedPlace], store: TransitStore) -> Favourite? {
        for place in places {
            guard let stopID = place.stopID,
                  let stopIndex = store.stops.firstIndex(where: { $0.id == stopID }) else {
                continue
            }
            return Favourite(place: place, stop: store.stops[stopIndex], stopIndex: stopIndex)
        }
        return nil
    }

    static func departures(
        for favourite: Favourite,
        store: TransitStore,
        now: Date,
        limit: Int = 3
    ) -> [WidgetDeparture] {
        guard limit > 0,
              store.stops.indices.contains(favourite.stopIndex),
              store.routeIndicesByStop.indices.contains(favourite.stopIndex) else {
            return []
        }
        let mask = TransitClock.dayMask(for: now)
        let seconds = TransitClock.secondsSinceMidnight(now)
        let stopName = favourite.stop.name
        var bestByLineAndHeadsign: [String: WidgetDeparture] = [:]

        for routeIndex in store.routeIndicesByStop[favourite.stopIndex].sorted() {
            guard let route = store.route(at: routeIndex) else { continue }
            for direction in store.directions(for: routeIndex) where direction.stopIndices.contains(favourite.stopIndex) {
                guard let next = store.nextArrival(
                    routeIndex: routeIndex,
                    direction: direction.direction,
                    stopIndex: favourite.stopIndex,
                    after: seconds,
                    mask: mask
                ) else { continue }
                let headsign = direction.headsign.isEmpty ? next.trip.headsign : direction.headsign
                let departure = TransitClock.date(secondsSinceMidnight: next.arrival, on: now)
                let key = "\(route.id)|\(headsign)"
                let candidate = WidgetDeparture(
                    id: "\(route.id)|\(headsign)|\(Int(departure.timeIntervalSince1970))",
                    lineName: route.shortName,
                    headsign: headsign,
                    mode: WidgetTransitMode(modeRaw: route.mode.rawValue),
                    departure: departure,
                    stopName: stopName,
                    colorHex: route.colorHex
                )
                if let existing = bestByLineAndHeadsign[key], existing.departure <= departure {
                    continue
                }
                bestByLineAndHeadsign[key] = candidate
            }
        }

        return bestByLineAndHeadsign.values
            .sorted {
                if $0.departure != $1.departure { return $0.departure < $1.departure }
                if $0.lineName != $1.lineName { return $0.lineName < $1.lineName }
                return $0.headsign < $1.headsign
            }
            .prefix(limit)
            .map { $0 }
    }
}

/// Builds the versioned App Group payload from live app state. The departure
/// list covers the favourite saved stop; `currentTrip` is nil unless a trip is
/// actually being followed.
enum WidgetPayloadPublisher {
    static func makePayload(
        savedPlaces: [SavedPlace],
        lastKnown: SharedLocation?,
        store: TransitStore,
        now: Date,
        currentTrip: WidgetCurrentTrip?
    ) -> WidgetPayload {
        let favourite = WidgetDeparturePlanner.favouriteStop(in: savedPlaces, store: store)
        let favouriteStop = favourite.map {
            WidgetFavouriteStop(
                placeID: $0.place.id,
                name: $0.place.name,
                stopID: $0.stop.id,
                latitude: $0.place.latitude,
                longitude: $0.place.longitude
            )
        }
        let departures = favourite.map {
            WidgetDeparturePlanner.departures(for: $0, store: store, now: now)
        } ?? []
        return WidgetPayload(
            version: WidgetPayload.currentVersion,
            generatedAt: now,
            savedPlaces: savedPlaces,
            lastKnownLocation: lastKnown,
            favouriteStop: favouriteStop,
            nextDepartures: departures,
            currentTrip: currentTrip
        )
    }

    /// Snapshot of the followed journey for the Trip widget. Returns nil when
    /// no trip is running, which is the widget's idle condition.
    static func makeCurrentTrip(
        isRiding: Bool,
        journey: TransitJourney?,
        rideIndex: Int,
        navigation: TripNavigationInstruction?,
        destinationName: String,
        store: TransitStore,
        stopsRemaining: Int?,
        now: Date
    ) -> WidgetCurrentTrip? {
        guard isRiding,
              let journey,
              let ride = ride(at: rideIndex, in: journey) else {
            return nil
        }
        let route = ride.routeIndex.flatMap { store.route(at: $0) }
        let lineName = ride.routeShortName ?? route?.shortName ?? "HowToGo"
        let mode = WidgetTransitMode(modeRaw: ride.mode?.rawValue ?? route?.mode.rawValue ?? "")
        let headsign = ride.headsign ?? ""
        let fallbackInstruction: String
        if !headsign.isEmpty {
            fallbackInstruction = headsign
        } else {
            fallbackInstruction = lineName
        }
        let arrival = navigation?.arrival ?? ride.arrival ?? now
        let destination = destinationName.isEmpty ? (ride.headsign ?? lineName) : destinationName
        return WidgetCurrentTrip(
            journeyID: journey.id,
            lineName: lineName,
            headsign: headsign,
            mode: mode,
            routeColorHex: route?.colorHex,
            destinationName: destination,
            instruction: navigation?.primary ?? fallbackInstruction,
            nextStep: navigation?.next,
            phaseTitle: navigation?.phaseTitle ?? "",
            symbolName: navigation?.symbol ?? mode.symbolName,
            progress: min(1, max(0, navigation?.progress ?? 0)),
            stopsRemaining: stopsRemaining,
            arrival: arrival
        )
    }

    private static func ride(at index: Int, in journey: TransitJourney) -> TransitJourneyLeg? {
        let rides = journey.rideLegs
        guard !rides.isEmpty else { return nil }
        let clamped = min(max(index, 0), rides.count - 1)
        return rides[clamped]
    }
}
