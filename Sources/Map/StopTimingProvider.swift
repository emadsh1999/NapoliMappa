import Foundation
import CoreLocation

/// A single departure row for the stop timing card.
struct StopTimingRow: Equatable, Sendable {
    /// Minutes until arrival (0 = due now).
    let minutes: Int
    /// Clock time in Naples time, e.g. "08:43".
    let clockTime: String
    /// `.live` when a realtime prediction overrides the timetable, otherwise
    /// `.scheduled`.
    let tag: Tag

    enum Tag: Equatable, Sendable {
        case live
        case scheduled
    }
}

/// The result of timing a stop: up to 4 departures plus service/approaching
/// flags the card renders.
struct StopTimingResult: Equatable, Sendable {
    /// Upcoming departures, ordered soonest first, capped at 4.
    let rows: [StopTimingRow]
    /// True when no departure remains on this calendar day.
    let noServiceToday: Bool
    /// True when a live vehicle is at or approaching this stop.
    let isApproaching: Bool
}

/// One line/direction/stop combination the timing card can display. Bus
/// stops inherit the tracked surface line; a tram station carries one option
/// per tram line that calls there.
struct StopTimingOption: Equatable, Identifiable, Sendable {
    let routeIndex: Int
    let directionID: String
    let direction: Int
    let headsign: String
    let stopIndex: Int

    /// A station is served at most once per line (the resolver picks one
    /// direction), so the route index uniquely identifies the option.
    var id: Int { routeIndex }
}

/// The target of the stop-timing card: either a numbered bus/trolleybus stop
/// on the tracked line (`stationIndex == nil`) or a tram station with its
/// tram line options.
struct StopTimingTarget: Equatable, Sendable {
    let stationIndex: Int?
    let stopName: String
    let options: [StopTimingOption]

    var isTram: Bool { stationIndex != nil }
    var isBus: Bool { stationIndex == nil }
}

/// Resolves which tram line(s) the stop-timing card can show for a station.
/// Metro, rail and funicular stations return no options: the timing card is
/// scoped to buses and trams only.
enum TramStationTimingResolver {
    /// Every tram line calling at `station`, paired with a direction and a
    /// physical member stop the line actually serves. `preferredRouteIndex`
    /// and `preferredDirectionID` (the rider's tracked line, when it is a
    /// tram) are placed first and used for direction choice when possible.
    static func options(
        for station: Station,
        store: TransitStore,
        preferredRouteIndex: Int? = nil,
        preferredDirectionID: String? = nil
    ) -> [StopTimingOption] {
        var options: [StopTimingOption] = []
        for line in station.lines where line.mode == .tram {
            let routeIndex = line.routeIndex
            guard store.route(at: routeIndex)?.mode == .tram else { continue }
            let directions = store.directions(for: routeIndex)
            guard !directions.isEmpty else { continue }

            func stop(on direction: RouteDirection) -> Int? {
                let calls = direction.stopIndices.filter { station.stopIndices.contains($0) }
                return calls.first { stopIndex in
                    store.routeIndicesByStop.indices.contains(stopIndex)
                        && store.routeIndicesByStop[stopIndex].contains(routeIndex)
                } ?? calls.first
            }

            let preferred = preferredRouteIndex == routeIndex
                ? directions.first { $0.id == preferredDirectionID && stop(on: $0) != nil }
                : nil
            guard let direction = preferred ?? directions.first(where: { stop(on: $0) != nil }),
                  let stopIndex = stop(on: direction) else { continue }
            options.append(StopTimingOption(
                routeIndex: routeIndex,
                directionID: direction.id,
                direction: direction.direction,
                headsign: direction.headsign,
                stopIndex: stopIndex
            ))
        }
        if let preferredRouteIndex,
           let position = options.firstIndex(where: { $0.routeIndex == preferredRouteIndex }),
           position > 0 {
            let preferred = options.remove(at: position)
            options.insert(preferred, at: 0)
        }
        return options
    }
}

/// Pure stop-timing engine. Given a line/direction/stop and a clock, returns
/// the next departures with live overrides where available. No side effects,
/// no networking, no dependence on the global 1-second tick — ideal for the
/// stop timing card that refreshes only while it is visible.
enum StopTimingProvider {
    /// Maximum number of departures shown on the card.
    static let maxRows = 4

    /// How close a live vehicle must be to the stop to report "Bus approaching".
    static let approachingMetres: CLLocationDistance = 250

    static func times(
        store: TransitStore,
        routeIndex: Int,
        direction: Int,
        stopIndex: Int,
        now: Date,
        snapshot: ANMRealtimeSnapshot?
    ) -> StopTimingResult {
        let seconds = TransitClock.secondsSinceMidnight(now)
        let mask = TransitClock.dayMask(for: now)

        guard store.directions(for: routeIndex).contains(where: { $0.direction == direction }),
              let stop = store.stop(at: stopIndex) else {
            return StopTimingResult(rows: [], noServiceToday: true, isApproaching: false)
        }

        var combined: [StopTimingRow] = []
        for trip in store.trips(routeIndex: routeIndex, direction: direction)
            where trip.dayMask & mask != 0 {
            guard let entry = trip.stops.first(where: { $0.stopIndex == stopIndex }) else { continue }
            var tag: StopTimingRow.Tag = .scheduled
            var arrival = entry.arrival
            if let updates = snapshot?.stopUpdates[trip.externalID],
               let update = updates[stop.id] {
                if let time = update.time {
                    arrival = TransitClock.secondsSinceMidnight(time)
                    tag = .live
                } else if let delay = update.delay {
                    arrival = entry.arrival + delay
                    tag = .live
                }
            }
            // Only departures at or after now (midnight wrap normalised).
            let normalized = ((arrival % 86_400) + 86_400) % 86_400
            let minutes: Int
            if normalized >= seconds {
                minutes = (normalized - seconds) / 60
            } else {
                // The departure is after midnight relative to now.
                minutes = (normalized + 86_400 - seconds) / 60
            }
            guard minutes >= 0 else { continue }
            combined.append(StopTimingRow(
                minutes: max(0, minutes),
                clockTime: TransitClock.timeString(secondsSinceMidnight: normalized),
                tag: tag
            ))
        }
        combined.sort { $0.minutes < $1.minutes }

        let rows = Array(combined.prefix(Self.maxRows))

        // No service today: no scheduled trip serves this stop at/after now.
        let anyToday = store.trips(routeIndex: routeIndex, direction: direction).contains {
            $0.dayMask & mask != 0
                && $0.stops.contains { $0.stopIndex == stopIndex && $0.arrival >= seconds }
        }
        let noServiceToday = rows.isEmpty && !anyToday

        // Bus approaching: any live vehicle on this route near the stop.
        let routeID = store.route(at: routeIndex)?.id
        let isApproaching = snapshot?.vehicles.contains { vehicle in
            guard routeID.map({ vehicle.routeID == $0 }) ?? false,
                  let vehicleCoord = vehicle.coordinate as CLLocationCoordinate2D? else { return false }
            return CLLocation(latitude: stop.latitude, longitude: stop.longitude)
                .distance(from: CLLocation(latitude: vehicleCoord.latitude,
                                           longitude: vehicleCoord.longitude))
                <= Self.approachingMetres
        } ?? false

        return StopTimingResult(rows: rows, noServiceToday: noServiceToday, isApproaching: isApproaching)
    }
}
