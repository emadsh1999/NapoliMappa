import Foundation
import ActivityKit

/// The four states shown by the lock-screen and Dynamic Island Live Activity.
/// The app is the source of truth; the widget only renders what was pushed.
enum TripPhase: String, Codable, Hashable, Sendable {
    case walking
    case waiting
    case onBoard
    case arrived

    var title: String {
        switch self {
        case .walking: return "Walk to the stop"
        case .waiting: return "Waiting for the bus"
        case .onBoard: return "On board"
        case .arrived: return "Arrived"
        }
    }

    var symbol: String {
        switch self {
        case .walking: return "figure.walk"
        case .waiting: return "clock.fill"
        case .onBoard: return "bus.fill"
        case .arrived: return "checkmark.circle.fill"
        }
    }
}

/// Attributes shared by the app and the widget extension. Only bus legs with
/// live ANM capability reach this structure — see `TripActivityBuilder`.
struct TripActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: TripPhase
        var routeShortName: String
        var headsign: String
        var lineColorHex: String?
        var boardingStopName: String
        var alightingStopName: String
        var departure: Date
        var arrival: Date
        var updatedAt: Date
        var minutesToDeparture: Int
        var stopsAway: Int?
        var stopsRemaining: Int?
        var isRealtime: Bool
        var message: String
    }

    var journeyID: String
    var originName: String
    var destinationName: String
}
