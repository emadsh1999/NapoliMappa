import Foundation

/// Decides whether a Live Activity update carries a visible instruction or
/// phase change. Timestamps, countdown ticks, progress-fraction nudges and
/// stop-count drift are deliberately excluded: the countdown self-updates via
/// `Text(timerInterval:)` and the coordinator still refreshes at most once
/// every 15 seconds, keeping the Live Activity update rate low.
enum TripActivityChange {
    static func isMeaningful(
        from old: TripActivityAttributes.ContentState?,
        to new: TripActivityAttributes.ContentState
    ) -> Bool {
        guard let old else { return true }
        return old.phase != new.phase
            || old.routeShortName != new.routeShortName
            || old.headsign != new.headsign
            || old.lineColorHex != new.lineColorHex
            || old.boardingStopName != new.boardingStopName
            || old.alightingStopName != new.alightingStopName
            || old.message != new.message
            || old.nextStep != new.nextStep
            || old.modeSymbol != new.modeSymbol
            || old.isRealtime != new.isRealtime
            || old.legIndex != new.legIndex
            || old.legCount != new.legCount
    }
}
