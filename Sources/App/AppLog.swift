import Foundation
import os

/// Central logging and signposting. Coordinates, place names, stop names and
/// line identifiers are logged as private; counts and durations are public.
enum AppLog {
    static let subsystem = "com.EmadShakerTamrin.HowToGo"

    static let planner = Logger(subsystem: subsystem, category: "planner")
    static let realtime = Logger(subsystem: subsystem, category: "realtime")
    static let walking = Logger(subsystem: subsystem, category: "walking")
    static let data = Logger(subsystem: subsystem, category: "data")
    static let personalisation = Logger(subsystem: subsystem, category: "personalisation")
    static let liveActivity = Logger(subsystem: subsystem, category: "liveactivity")
    static let trip = Logger(subsystem: subsystem, category: "trip")
    static let map = Logger(subsystem: subsystem, category: "map")
    static let widget = Logger(subsystem: subsystem, category: "widget")

    /// All Instruments intervals use the `PointsOfInterest` category so the
    /// Points of Interest template shows them directly.
    static let plannerSignposter = OSSignposter(
        subsystem: subsystem,
        category: "PointsOfInterest"
    )
    static let walkingSignposter = OSSignposter(
        subsystem: subsystem,
        category: "PointsOfInterest"
    )
    static let dataSignposter = OSSignposter(
        subsystem: subsystem,
        category: "PointsOfInterest"
    )
    static let mapSignposter = OSSignposter(
        subsystem: subsystem,
        category: "PointsOfInterest"
    )
    static let refreshSignposter = OSSignposter(
        subsystem: subsystem,
        category: "PointsOfInterest"
    )
}
