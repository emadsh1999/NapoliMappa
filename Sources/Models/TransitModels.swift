import Foundation
import CoreLocation

// MARK: - Transit mode

enum TransitMode: String, Codable, CaseIterable {
    case bus
    case tram
    case trolleybus
    case metro
    case rail
    case funicular
    case ferry

    /// Surface bus network (bus, tram, trolleybus) — the app's live-tracking scope.
    var isRoadTransit: Bool {
        switch self {
        case .bus, .tram, .trolleybus: return true
        default: return false
        }
    }

    var emoji: String {
        switch self {
        case .bus: return "🚌"
        case .tram: return "🚋"
        case .trolleybus: return "🚎"
        case .metro: return "🚇"
        case .rail: return "🚆"
        case .funicular: return "🚠"
        case .ferry: return "⛴️"
        }
    }

    var displayName: String {
        switch self {
        case .bus: return "Bus"
        case .tram: return "Tram"
        case .trolleybus: return "Filobus"
        case .metro: return "Metro"
        case .rail: return "Treno"
        case .funicular: return "Funicolare"
        case .ferry: return "Traghetto"
        }
    }

    /// Maps a GTFS `route_type` value to a `TransitMode`.
    init?(gtfsRouteType: Int) {
        switch gtfsRouteType {
        case 0: self = .tram
        case 1: self = .metro
        case 2: self = .rail
        case 3: self = .bus
        case 4: self = .ferry
        case 7: self = .funicular
        case 11: self = .trolleybus
        default: return nil
        }
    }
}

// MARK: - Stop

struct Stop: Identifiable, Hashable {
    let id: String
    let name: String
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    static func == (lhs: Stop, rhs: Stop) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Route

struct TransitRoute: Identifiable, Hashable {
    let id: String
    let shortName: String
    let longName: String
    let mode: TransitMode
    let colorHex: String?
    let agency: String?

    init(id: String, shortName: String, longName: String, mode: TransitMode, colorHex: String?, agency: String? = nil) {
        self.id = id
        self.shortName = shortName
        self.longName = longName
        self.mode = mode
        self.colorHex = colorHex
        self.agency = agency
    }

    static func == (lhs: TransitRoute, rhs: TransitRoute) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Trip / stop time

struct StopTime {
    let stopID: String
    /// Seconds since midnight, as defined by GTFS.
    let arrivalSeconds: Int
    let departureSeconds: Int
}

struct Trip {
    let id: String
    let routeID: String
    let headsign: String
    let stopTimes: [StopTime]
}

// MARK: - Vehicle

struct Vehicle: Identifiable {
    let id: String
    let routeID: String
    let label: String
    let mode: TransitMode
    let latitude: Double
    let longitude: Double
    let bearing: Double?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
