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
    case finalWalk
    case arrived

    var title: String {
        switch self {
        case .walkingToStop: return String(localized: "Walk to the stop")
        case .waitingAtStop: return String(localized: "Waiting at the stop")
        case .onBoard: return String(localized: "On board")
        case .transferWalk: return String(localized: "Transfer walk")
        case .finalWalk: return String(localized: "Final walk")
        case .arrived: return String(localized: "Arrived")
        }
    }

    var symbol: String {
        switch self {
        case .walkingToStop: return "figure.walk"
        case .waitingAtStop: return "clock.fill"
        case .onBoard: return "bus.fill"
        case .transferWalk: return "figure.walk.circle"
        case .finalWalk: return "figure.walk.circle.fill"
        case .arrived: return "checkmark.circle.fill"
        }
    }

    var isWalking: Bool {
        self == .walkingToStop || self == .transferWalk || self == .finalWalk
    }

    var isWaiting: Bool {
        self == .waitingAtStop
    }

    /// Whether the big Live Activity countdown counts down to arrival
    /// (on board / final walk) rather than to the next departure.
    var countsDownToArrival: Bool {
        self == .onBoard || self == .finalWalk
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
        /// The quieter second line from `TripNavigator` (“Board line …”).
        var nextStep: String? = nil
        /// 0…1 progress through the whole journey for the thin progress bar.
        var progress: Double? = nil
        /// Self-updating `Text(timerInterval:)` target: the next departure
        /// while walking/waiting, or arrival while on board / final walk.
        var countdown: Date? = nil
        /// SF Symbol for the current mode/phase (bus, tram, train, walk…).
        var modeSymbol: String? = nil

        var isScheduled: Bool { !isRealtime }

        var progressFraction: Double {
            min(max(progress ?? 0, 0), 1)
        }

        var nextStepText: String? {
            guard let nextStep, !nextStep.isEmpty else { return nil }
            return nextStep
        }

        var symbolName: String {
            guard let modeSymbol, !modeSymbol.isEmpty else { return phase.symbol }
            return modeSymbol
        }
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
