import Foundation

/// Values exchanged between the phone and the watch. The watch never talks to
/// the transit backend: it only renders what the phone sends, and sends back
/// small "route here" requests. This file is compiled into both targets.
enum WatchMessageKey {
    static let savedPlaces = "savedPlaces"
    static let trip = "trip"
    static let routeRequest = "routeRequest"
    static let requestAccepted = "requestAccepted"
}

/// The five states shown on the watch, mirrored from the phone's `TripPhase`
/// without importing ActivityKit on watchOS.
enum WatchTripPhase: String, Codable, Hashable, Sendable {
    case walkingToStop
    case waitingAtStop
    case onBoard
    case transferWalk
    case arrived

    var title: String {
        switch self {
        case .walkingToStop: return "Walk"
        case .waitingAtStop: return "Waiting"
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

/// A saved place as the watch needs it: enough to show and to ask the phone to
/// route, without the GTFS bundle or the App Group.
struct WatchSavedPlace: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let subtitle: String?
    let latitude: Double
    let longitude: Double

    init(
        id: String,
        name: String,
        subtitle: String? = nil,
        latitude: Double,
        longitude: Double
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ place: SavedPlace) {
        self.init(
            id: place.id,
            name: place.name,
            subtitle: place.subtitle,
            latitude: place.latitude,
            longitude: place.longitude
        )
    }
}

/// A read-only view of the bus trip the phone is following. It is a value type
/// so it can be encoded into `updateApplicationContext` and `sendMessage`.
struct WatchTripSnapshot: Codable, Hashable, Sendable {
    let journeyID: String
    let phase: WatchTripPhase
    let routeShortName: String
    let headsign: String
    let lineColorHex: String?
    let boardingStopName: String
    let alightingStopName: String
    let departure: Date
    let arrival: Date
    let updatedAt: Date
    let minutesToDeparture: Int
    let stopsRemaining: Int?
    let stopsAway: Int?
    let message: String
    let isRealtime: Bool
    let legIndex: Int
    let legCount: Int

    var isFinished: Bool { phase == .arrived }
    var isScheduled: Bool { !isRealtime }
}

/// A request from the watch for the phone to show directions to a saved place.
/// Coordinates are included so the phone can still route if the place was
/// renamed or deleted since the last sync.
struct WatchRouteRequest: Codable, Hashable, Sendable {
    let placeID: String
    let name: String
    let subtitle: String?
    let latitude: Double
    let longitude: Double
    let requestedAt: Date

    init(place: WatchSavedPlace, requestedAt: Date = Date()) {
        self.placeID = place.id
        self.name = place.name
        self.subtitle = place.subtitle
        self.latitude = place.latitude
        self.longitude = place.longitude
        self.requestedAt = requestedAt
    }
}

/// Small JSON helpers shared by both sides.
enum WatchPayloadCodec {
    static func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}
