import Foundation
import ActivityKit

/// The phases shown by the lock-screen and Dynamic Island Live Activity.
/// They mirror `TripProgressPhase` but live in a target shared with the widget,
/// which does not compile the transit store or planner.
enum TripPhase: String, Codable, Hashable, Sendable, CaseIterable {
    case walkingToStop
    case waitingAtStop
    case onBoard
    case transferWalk
    case arrived

    var title: String {
        switch self {
        case .walkingToStop: return "Walk to the stop"
        case .waitingAtStop: return "Waiting at the stop"
        case .onBoard: return "On board"
        case .transferWalk: return "Transfer walk"
        case .arrived: return "Arrived"
        }
    }

    var symbol: String {
        switch self {
        case .walkingToStop: return "figure.walk"
        case .waitingAtStop: return "clock.fill"
        case .onBoard: return "bus.fill"
        case .transferWalk: return "figure.walk.circle"
        case .arrived: return "checkmark.circle.fill"
        }
    }

    var isWalking: Bool {
        self == .walkingToStop || self == .transferWalk
    }

    var isWaiting: Bool {
        self == .waitingAtStop
    }
}

/// Attributes shared by the app and the widget extension. Every journey with a
/// ride leg reaches this structure, whether the line is a live ANM bus or a
/// scheduled metro, rail, tram, funicular or EAV service. The app decides the
/// `isRealtime` flag; the widget only renders it.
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
        /// 1-based current ride leg and total ride legs, so the lock screen,
        /// Dynamic Island and watch can all say “leg 2 of 3”.
        var legIndex: Int
        var legCount: Int

        var isScheduled: Bool { !isRealtime }
    }

    var journeyID: String
    var originName: String
    var destinationName: String
}

/// Deep link used by the Live Activity (and any widget showing a followed
/// trip) to bring the app back to the current-leg map.
enum TripActivityLink {
    static let scheme = "howtogo"
    static let tripHost = "trip"

    static var url: URL {
        URL(string: "\(scheme)://\(tripHost)")
            ?? URL(fileURLWithPath: "/")
    }

    static func isTrip(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == scheme else { return false }
        let host = url.host?.lowercased()
        let path = url.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        return host == tripHost || path == tripHost
    }
}
