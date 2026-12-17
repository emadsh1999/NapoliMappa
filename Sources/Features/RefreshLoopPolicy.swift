import Foundation

/// How often the map/model clock needs to tick. The idle state has no timer at
/// all, which is what keeps CPU near zero with an untouched map.
enum RefreshCadence: Equatable, Sendable {
    case idle
    case slow
    case fast

    /// Seconds between refreshes, or `nil` when no loop should exist.
    var interval: TimeInterval? {
        switch self {
        case .idle: return nil
        case .slow: return 15
        case .fast: return 1
        }
    }
}

enum RefreshLoopPolicy {
    /// - Following an active trip or waiting: 1 s so progress, follow-camera and
    ///   live-activity throttling stay current.
    /// - Route, journey or directions visible: 15 s, matching the realtime
    ///   poll and minute-granular countdowns.
    /// - Nothing selected, or backgrounded without a trip, or an arrived trip:
    ///   no loop.
    static func cadence(
        isRiding: Bool,
        tripArrived: Bool,
        isWaiting: Bool,
        hasRouteActivity: Bool,
        isSceneActive: Bool
    ) -> RefreshCadence {
        if isWaiting { return .fast }
        if isRiding, !tripArrived { return .fast }
        if tripArrived { return .idle }
        guard isSceneActive else { return .idle }
        return hasRouteActivity ? .slow : .idle
    }
}
