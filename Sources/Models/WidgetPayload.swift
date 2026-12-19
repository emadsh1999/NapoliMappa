import Foundation

/// Transit mode stored in the widget payload. The widget target does not
/// compile the full timetable model, so this small Codable mirror carries the
/// raw GTFS mode and the SF Symbol the widget renders.
enum WidgetTransitMode: String, Codable, Equatable, Sendable {
    case bus
    case tram
    case trolleybus
    case metro
    case rail
    case funicular
    case ferry
    case other

    init(modeRaw: String) {
        self = WidgetTransitMode(rawValue: modeRaw.lowercased()) ?? .other
    }

    var symbolName: String {
        switch self {
        case .bus: return "bus.fill"
        case .tram: return "tram.fill"
        case .trolleybus: return "bus.doubledecker.fill"
        case .metro: return "tram.fill.tunnel"
        case .rail: return "train.side.front.car"
        case .funicular: return "cablecar.fill"
        case .ferry: return "ferry.fill"
        case .other: return "point.topleft.down.to.point.bottomright.curvepath"
        }
    }
}

/// The saved place used as the rider's favourite stop for the next-departures
/// widgets. `placeID` links a tap back to the saved-place route deep link.
struct WidgetFavouriteStop: Codable, Equatable, Sendable {
    let placeID: String
    let name: String
    let stopID: String
    let latitude: Double
    let longitude: Double
}

/// One upcoming departure from the favourite stop, computed by the app from
/// the bundled timetable. Widgets never fetch the live feed themselves.
struct WidgetDeparture: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let lineName: String
    let headsign: String
    let mode: WidgetTransitMode
    let departure: Date
    let stopName: String
    let colorHex: String?
}

/// Snapshot of the trip the rider is following right now. Nil whenever no trip
/// is running, which is what keeps the Trip widget in its idle state.
struct WidgetCurrentTrip: Codable, Equatable, Sendable {
    let journeyID: String
    let lineName: String
    let headsign: String
    let mode: WidgetTransitMode
    let routeColorHex: String?
    let destinationName: String
    let instruction: String
    let nextStep: String?
    let phaseTitle: String
    let symbolName: String
    let progress: Double
    let stopsRemaining: Int?
    let arrival: Date
}

/// Versioned payload written by the app to the App Group and read by every
/// widget and Lock Screen accessory. Bump `currentVersion` whenever the shape
/// changes incompatibly; readers reject other versions instead of showing
/// half-decoded data.
struct WidgetPayload: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int
    var generatedAt: Date
    var savedPlaces: [SavedPlace]
    var lastKnownLocation: SharedLocation?
    var favouriteStop: WidgetFavouriteStop?
    var nextDepartures: [WidgetDeparture]
    var currentTrip: WidgetCurrentTrip?

    init(
        version: Int = WidgetPayload.currentVersion,
        generatedAt: Date,
        savedPlaces: [SavedPlace],
        lastKnownLocation: SharedLocation? = nil,
        favouriteStop: WidgetFavouriteStop? = nil,
        nextDepartures: [WidgetDeparture] = [],
        currentTrip: WidgetCurrentTrip? = nil
    ) {
        self.version = version
        self.generatedAt = generatedAt
        self.savedPlaces = savedPlaces
        self.lastKnownLocation = lastKnownLocation
        self.favouriteStop = favouriteStop
        self.nextDepartures = nextDepartures
        self.currentTrip = currentTrip
    }

    /// Content equality ignoring the write timestamp, so a refresh loop does
    /// not reload widget timelines when nothing the rider sees changed.
    func hasSameContent(as other: WidgetPayload) -> Bool {
        version == other.version
            && savedPlaces == other.savedPlaces
            && lastKnownLocation == other.lastKnownLocation
            && favouriteStop == other.favouriteStop
            && nextDepartures == other.nextDepartures
            && currentTrip == other.currentTrip
    }

    /// Explicitly empty payload (not a setup state): the app is configured
    /// but the rider has no saved places, stops or trips yet.
    static let empty = WidgetPayload(
        generatedAt: Date(timeIntervalSince1970: 0),
        savedPlaces: []
    )

    /// Realistic stand-in data for `.placeholder`, gallery snapshots and
    /// SwiftUI previews. Never written to the App Group.
    static func sample(now: Date = Date()) -> WidgetPayload {
        let home = SavedPlace(
            id: "sample-home",
            name: "Home",
            subtitle: "Vomero",
            latitude: 40.8437,
            longitude: 14.2527
        )
        let work = SavedPlace(
            id: "sample-work",
            name: "Work",
            subtitle: "Piazza Garibaldi",
            latitude: 40.8525,
            longitude: 14.2695
        )
        let duomo = SavedPlace(
            id: "sample-duomo",
            name: "Duomo",
            subtitle: "Linea 1",
            latitude: 40.8476,
            longitude: 14.2617,
            stopID: "ANM:6348"
        )
        let station = WidgetFavouriteStop(
            placeID: duomo.id,
            name: duomo.name,
            stopID: duomo.stopID ?? "ANM:6348",
            latitude: duomo.latitude,
            longitude: duomo.longitude
        )
        let departures = [
            WidgetDeparture(
                id: "sample-dep-1",
                lineName: "L1",
                headsign: "Piscinola",
                mode: .metro,
                departure: now.addingTimeInterval(3 * 60),
                stopName: duomo.name,
                colorHex: "F2C14E"
            ),
            WidgetDeparture(
                id: "sample-dep-2",
                lineName: "151",
                headsign: "Garibaldi",
                mode: .bus,
                departure: now.addingTimeInterval(7 * 60),
                stopName: duomo.name,
                colorHex: "2F6FB0"
            ),
            WidgetDeparture(
                id: "sample-dep-3",
                lineName: "L1",
                headsign: "Piscinola",
                mode: .metro,
                departure: now.addingTimeInterval(11 * 60),
                stopName: duomo.name,
                colorHex: "F2C14E"
            )
        ]
        let trip = WidgetCurrentTrip(
            journeyID: "sample-trip",
            lineName: "L1",
            headsign: "Piscinola",
            mode: .metro,
            routeColorHex: "F2C14E",
            destinationName: "Piazza Garibaldi",
            instruction: "Get off at Museo",
            nextStep: "Walk 3 min to Piazza Garibaldi",
            phaseTitle: "On board",
            symbolName: "tram.fill.tunnel",
            progress: 0.42,
            stopsRemaining: 4,
            arrival: now.addingTimeInterval(14 * 60)
        )
        return WidgetPayload(
            generatedAt: now,
            savedPlaces: [home, work, duomo],
            lastKnownLocation: SharedLocation(
                latitude: 40.8437,
                longitude: 14.2527,
                updatedAt: now
            ),
            favouriteStop: station,
            nextDepartures: departures,
            currentTrip: trip
        )
    }
}

/// App Group persistence for the widget payload, keyed separately from the
/// saved-places and last-known-location values so older app versions keep
/// working. A missing value or any version other than `currentVersion` is
/// reported as nil so widgets show their setup placeholder.
enum WidgetPayloadStore {
    static let storageKey = StorageKey.widgetPayload

    static func load(from defaults: UserDefaults? = AppGroupSupport.sharedDefaults) -> WidgetPayload? {
        guard let defaults,
              let data = defaults.data(forKey: storageKey),
              let payload = try? JSONDecoder().decode(WidgetPayload.self, from: data),
              payload.version == WidgetPayload.currentVersion else {
            return nil
        }
        return payload
    }

    static func save(_ payload: WidgetPayload, to defaults: UserDefaults? = AppGroupSupport.sharedDefaults) {
        var stored = payload
        stored.version = WidgetPayload.currentVersion
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults?.set(data, forKey: storageKey)
    }

    static func clear(from defaults: UserDefaults? = AppGroupSupport.sharedDefaults) {
        defaults?.removeObject(forKey: storageKey)
    }
}
