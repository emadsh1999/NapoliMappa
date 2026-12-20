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
