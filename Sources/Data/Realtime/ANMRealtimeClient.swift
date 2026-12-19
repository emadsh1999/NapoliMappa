import Foundation
import CoreLocation

// MARK: - Public models

struct RealtimeVehicle: Sendable {
    let id: String
    let routeID: String
    let direction: Int?
    let coordinate: CLLocationCoordinate2D
    let bearing: Double?
    let label: String?
    let tripID: String?
    let timestamp: Date?
    /// GTFS-RT stop sequence the vehicle is working towards, when published.
    let currentStopSequence: Int?
    let currentStatus: String?
    let currentStopID: String?
}

struct RealtimeStopUpdate: Sendable {
    let delay: Int?
    let time: Date?
}

struct ANMRealtimeSnapshot: Sendable {
    let vehicles: [RealtimeVehicle]
    /// trip_id → stop_id → predicted arrival/delay
    let stopUpdates: [String: [String: RealtimeStopUpdate]]
    let fetchedAt: Date
}

// MARK: - Client

/// Measured ANM bus GPS + trip updates, published as GTFS-Realtime by BusOne.
///
/// BusOne is free for personal and non-profit use and asks clients to identify
/// themselves. For a public App Store release, contact BusOne for permission.
final class ANMRealtimeClient: Sendable {
    /// BusOne asks clients to identify themselves. The version is read from the
    /// app's Info.plist so it stays in sync with the real release version.
    static let clientIdentifier: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "HowToGo/\(version) (\(build); personal iOS app; github.com/emadsh1999/NapoliMappa)"
    }()

    private let vehiclesURL = URL(string: "https://proxy.busone.app/anm/gtfs-rt/vehicle-positions.json")
    private let tripsURL = URL(string: "https://proxy.busone.app/anm/gtfs-rt/trip-updates.json")

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    func fetch() async throws -> ANMRealtimeSnapshot {
        #if DEBUG
        if let directory = fixtureDirectory {
            async let vehiclesFeed: Feed = load(from: directory.appendingPathComponent("vehicle-positions.json"))
            async let tripsFeed: Feed = load(from: directory.appendingPathComponent("trip-updates.json"))
            let (vehicles, trips) = try await (vehiclesFeed, tripsFeed)
            return snapshot(vehicles: vehicles, trips: trips)
        }
        #endif

        guard let vehiclesURL, let tripsURL else { throw URLError(.badURL) }
        async let vehiclesFeed: Feed = get(vehiclesURL)
        async let tripsFeed: Feed = get(tripsURL)

        let (vehicles, trips) = try await (vehiclesFeed, tripsFeed)
        return snapshot(vehicles: vehicles, trips: trips)
    }

    /// Builds the app-facing snapshot from the two decoded feeds.
    private func snapshot(vehicles: Feed, trips: Feed) -> ANMRealtimeSnapshot {
        let now = Date()

        let parsedVehicles = vehicles.entity.compactMap { entity -> RealtimeVehicle? in
            guard let vehicle = entity.vehicle,
                  let position = vehicle.position,
                  let latitude = position.latitude,
                  let longitude = position.longitude,
                  let routeID = vehicle.trip?.routeID, !routeID.isEmpty else { return nil }

            let timestamp = vehicle.timestamp.map { Date(timeIntervalSince1970: TimeInterval($0.value)) }
            if let timestamp, now.timeIntervalSince(timestamp) > 120 { return nil }

            return RealtimeVehicle(
                id: vehicle.vehicle?.id ?? entity.id ?? "\(latitude),\(longitude)",
                routeID: routeID,
                direction: vehicle.trip?.directionID,
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                bearing: position.bearing,
                label: vehicle.vehicle?.label,
                tripID: vehicle.trip?.tripID,
                timestamp: timestamp,
                currentStopSequence: vehicle.currentStopSequence,
                currentStatus: vehicle.currentStatus,
                currentStopID: vehicle.stopID
            )
        }

        var stopUpdates: [String: [String: RealtimeStopUpdate]] = [:]
        for entity in trips.entity {
            guard let update = entity.tripUpdate,
                  let tripID = update.trip?.tripID, !tripID.isEmpty else { continue }

            var byStop: [String: RealtimeStopUpdate] = [:]
            for stopTime in update.stopTimeUpdate ?? [] {
                guard let stopID = stopTime.stopID, !stopID.isEmpty else { continue }
                let arrival = stopTime.arrival
                let departure = stopTime.departure
                let delay = (arrival?.delay?.value ?? departure?.delay?.value).map(Int.init)
                let time = arrival?.time?.value ?? departure?.time?.value
                guard delay != nil || time != nil else { continue }
                byStop[stopID] = RealtimeStopUpdate(
                    delay: delay,
                    time: time.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                )
            }
            if !byStop.isEmpty {
                stopUpdates[tripID] = byStop
            }
        }

        return ANMRealtimeSnapshot(
            vehicles: parsedVehicles,
            stopUpdates: stopUpdates,
            fetchedAt: now
        )
    }

    // MARK: Transport

    private func get<Value: Decodable>(_ url: URL) async throws -> Value {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.clientIdentifier, forHTTPHeaderField: "X-BusOne-Client")
        request.setValue("personal", forHTTPHeaderField: "X-BusOne-Use")
        request.setValue(Self.clientIdentifier, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    #if DEBUG
    /// Point `REALTIME_FIXTURE` at a directory containing the two feed JSON
    /// files to exercise the live path without network or service hours.
    private var fixtureDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["REALTIME_FIXTURE"] else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func load<Value: Decodable>(from url: URL) async throws -> Value {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Value.self, from: data)
    }

    /// Logs how well the live feed joins to the bundled timetable.
    ///
    /// `trip_id` is the only key that can place a vehicle on a scheduled trip,
    /// so this is the number that matters. `route_id` can only tint a vehicle
    /// and label it with a line number, not compute an ETA at a stop.
    static func logJoinStats(snapshot: ANMRealtimeSnapshot, store: TransitStore) {
        let vehicles = snapshot.vehicles
        guard !vehicles.isEmpty else {
            AppLog.realtime.debug("Join: 0 live vehicles in snapshot")
            return
        }

        let knownRoutes = Set(store.routes.map { route -> String in
            route.id.hasPrefix("ANM:") ? String(route.id.dropFirst(4)) : route.id
        })

        var tripMatched = 0
        var routeOnly = 0
        var unmatched = 0
        var withoutTripID = 0
        var tripUpdateMatched = 0
        var tripUpdateTotal = 0

        for vehicle in vehicles {
            let routeKnown = knownRoutes.contains(vehicle.routeID)
            let tripID = vehicle.tripID ?? ""

            if tripID.isEmpty {
                withoutTripID += 1
                if routeKnown { routeOnly += 1 } else { unmatched += 1 }
            } else if store.trip(externalID: tripID) != nil {
                tripMatched += 1
            } else if routeKnown {
                routeOnly += 1
            } else {
                unmatched += 1
            }
        }

        for tripID in snapshot.stopUpdates.keys {
            tripUpdateTotal += 1
            if store.trip(externalID: tripID) != nil {
                tripUpdateMatched += 1
            }
        }

        let percent = 100 * Double(tripMatched) / Double(vehicles.count)
        let joinable = vehicles.count - withoutTripID
        let joinablePercent = joinable > 0 ? 100 * Double(tripMatched) / Double(joinable) : 0
        let updatePercent = tripUpdateTotal > 0
            ? 100 * Double(tripUpdateMatched) / Double(tripUpdateTotal)
            : 0

        AppLog.realtime.debug(
            "Join: \(vehicles.count, privacy: .public) vehicles · trip_id matched \(tripMatched, privacy: .public) (\(percent, privacy: .public)%) · route_id only \(routeOnly, privacy: .public) · unmatched \(unmatched, privacy: .public) · no trip_id \(withoutTripID, privacy: .public)"
        )
        AppLog.realtime.debug(
            "Join: joinable trip_id \(joinablePercent, privacy: .public)% (\(tripMatched, privacy: .public)/\(joinable, privacy: .public)) · trip updates matched \(updatePercent, privacy: .public)% (\(tripUpdateMatched, privacy: .public)/\(tripUpdateTotal, privacy: .public))"
        )
    }
    #endif
}

// MARK: - GTFS-Realtime JSON

private struct Feed: Decodable {
    let entity: [Entity]

    enum CodingKeys: String, CodingKey { case entity }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entity = try container.decodeIfPresent([Entity].self, forKey: .entity) ?? []
    }
}

/// GTFS-Realtime comes in two JSON flavours: plain numbers, and the
/// protobuf-JSON mapping which encodes 64-bit integers as strings.
private struct FlexibleInt64: Decodable {
    let value: Int64

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int64.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = Int64(double)
        } else if let string = try? container.decode(String.self), let int = Int64(string) {
            value = int
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected an integer or an integer string"
            )
        }
    }
}

private struct Entity: Decodable {
    let id: String?
    let vehicle: VehicleEntity?
    let tripUpdate: TripUpdateEntity?

    enum CodingKeys: String, CodingKey {
        case id
        case vehicle
        case tripUpdate = "trip_update"
    }
}

private struct VehicleEntity: Decodable {
    let trip: TripDescriptor?
    let vehicle: VehicleDescriptor?
    let position: Position?
    let timestamp: FlexibleInt64?
    let currentStopSequence: Int?
    let currentStatus: String?
    let stopID: String?

    enum CodingKeys: String, CodingKey {
        case trip, vehicle, position, timestamp
        case currentStopSequence = "current_stop_sequence"
        case currentStatus = "current_status"
        case stopID = "stop_id"
    }
}

private struct TripUpdateEntity: Decodable {
    let trip: TripDescriptor?
    let stopTimeUpdate: [StopTimeUpdate]?

    enum CodingKeys: String, CodingKey {
        case trip
        case stopTimeUpdate = "stop_time_update"
    }
}

private struct TripDescriptor: Decodable {
    let tripID: String?
    let routeID: String?
    let directionID: Int?
    let startTime: String?
    let startDate: String?

    enum CodingKeys: String, CodingKey {
        case tripID = "trip_id"
        case routeID = "route_id"
        case directionID = "direction_id"
        case startTime = "start_time"
        case startDate = "start_date"
    }
}

private struct VehicleDescriptor: Decodable {
    let id: String?
    let label: String?
}

private struct Position: Decodable {
    let latitude: Double?
    let longitude: Double?
    let bearing: Double?
    let speed: Double?
}

private struct StopTimeUpdate: Decodable {
    let stopID: String?
    let stopSequence: Int?
    let arrival: StopEvent?
    let departure: StopEvent?

    enum CodingKeys: String, CodingKey {
        case stopID = "stop_id"
        case stopSequence = "stop_sequence"
        case arrival, departure
    }
}

private struct StopEvent: Decodable {
    let delay: FlexibleInt64?
    let time: FlexibleInt64?
}
