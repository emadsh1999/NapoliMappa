import Foundation

/// Decides whether a Live Activity update carries information the rider can
/// see (phase, leg, stop/ETA/message) or is only a timestamp refresh.
enum TripActivityChange {
    static func isMeaningful(
        from old: TripActivityAttributes.ContentState?,
        to new: TripActivityAttributes.ContentState
    ) -> Bool {
        guard let old else { return true }
        return old.phase != new.phase
            || old.routeShortName != new.routeShortName
            || old.headsign != new.headsign
            || old.boardingStopName != new.boardingStopName
            || old.alightingStopName != new.alightingStopName
            || old.departure != new.departure
            || old.arrival != new.arrival
            || old.minutesToDeparture != new.minutesToDeparture
            || old.stopsAway != new.stopsAway
            || old.stopsRemaining != new.stopsRemaining
            || old.isRealtime != new.isRealtime
            || old.message != new.message
            || old.legIndex != new.legIndex
            || old.legCount != new.legCount
    }
}
