import CoreLocation

// MARK: - Station display rules

/// The display rule for a stop on the map.
enum StopLayer: Equatable {
    /// A rail-like stop: always shown as a station circle.
    case station
    /// A bus stop while a bus line is chosen: large at a leg's boarding and
    /// alighting stops, medium inside the segment, faded elsewhere on the line.
    case busLarge
    case busMedium
    case busFaded

    var priority: Int {
        switch self {
        case .station: return 4
        case .busLarge: return 3
        case .busMedium: return 2
        case .busFaded: return 1
        }
    }
}

/// The selection role of a stop within a journey leg.
enum StopRole: Equatable {
    case none
    case boarding
    case alighting
    case inSegment
    case outside

    var priority: Int {
        switch self {
        case .boarding: return 4
        case .alighting: return 3
        case .inSegment: return 2
        case .outside: return 1
        case .none: return 0
        }
    }
}

/// A rail line serving a station.
struct StationLine: Hashable {
    let routeIndex: Int
    let shortName: String
    let mode: TransitMode
    let color: RouteColor
}

/// One station: rail stop records that sit at (roughly) the same place.
struct Station: Identifiable {
    let id: String
    /// Mean coordinate of the member stops.
    let coordinate: CLLocationCoordinate2D
    let stopIndices: [Int]
    let lines: [StationLine]

    var lineIDs: [String] { lines.map(\.shortName) }

    /// The station's mode when every line agrees; `nil` for an interchange.
    var primaryMode: TransitMode? {
        let modes = Set(lines.map(\.mode))
        return modes.count == 1 ? modes.first : nil
    }
}

/// Store-derived inputs used to derive stations and per-stop rules.
struct StationData {
    let stops: [Stop]
    let routes: [TransitRoute]
    /// Route indices serving each stop index.
    let routeIndicesByStop: [Set<Int>]

    func routeIndices(for stopIndex: Int) -> Set<Int> {
        routeIndicesByStop.indices.contains(stopIndex) ? routeIndicesByStop[stopIndex] : []
    }
}

/// A ride leg reduced to the stop sequence and boarding/alighting positions.
/// This is deliberately free of MapKit and `TransitJourney` so the stop
/// selection rules can be tested as pure functions.
struct RideStopPlan: Equatable {
    let routeIndex: Int
    let lineStopIndices: [Int]
    let boardingStopIndex: Int?
    let alightingStopIndex: Int?
    let isFocused: Bool
}

/// The resolved map style for one bus stop.
struct BusStopDisplay: Equatable {
    let stopIndex: Int
    let routeIndex: Int
    let layer: StopLayer
    let role: StopRole
    let isFocused: Bool

    var rank: Int { layer.priority * 10 + (isFocused ? 1 : 0) }
}

enum StopSelectionPolicy {
    /// Resolves the display layer and role for every stop on the chosen bus
    /// line(s). Every stop of the line is returned: boarding and alighting are
    /// large, stops between them are medium, and stops outside the segment are
    /// faded. When two legs serve the same stop the more important display wins.
    static func busStops(for plans: [RideStopPlan]) -> [Int: BusStopDisplay] {
        var result: [Int: BusStopDisplay] = [:]
        for plan in plans {
            for stopIndex in plan.lineStopIndices {
                let role = role(for: stopIndex, in: plan)
                let layer: StopLayer
                switch role {
                case .boarding, .alighting:
                    layer = .busLarge
                case .inSegment:
                    layer = .busMedium
                case .outside, .none:
                    layer = .busFaded
                }
                let candidate = BusStopDisplay(
                    stopIndex: stopIndex,
                    routeIndex: plan.routeIndex,
                    layer: layer,
                    role: role,
                    isFocused: plan.isFocused
                )
                if let existing = result[stopIndex], existing.rank >= candidate.rank {
                    continue
                }
                result[stopIndex] = candidate
            }
        }
        return result
    }

    /// The role of a stop inside one ride leg.
    static func role(for stopIndex: Int, in plan: RideStopPlan) -> StopRole {
        guard plan.lineStopIndices.contains(stopIndex) else { return .none }
        if stopIndex == plan.boardingStopIndex { return .boarding }
        if stopIndex == plan.alightingStopIndex { return .alighting }

        guard let boarding = plan.boardingStopIndex,
              let alighting = plan.alightingStopIndex,
              let boardingPosition = plan.lineStopIndices.firstIndex(of: boarding),
              let alightingPosition = plan.lineStopIndices.firstIndex(of: alighting),
              boardingPosition < alightingPosition else {
            return .outside
        }
        let position = plan.lineStopIndices.firstIndex(of: stopIndex) ?? -1
        return position > boardingPosition && position < alightingPosition
            ? .inSegment
            : .outside
    }

    /// The strongest role any ride leg gives to a station's member stops.
    static func stationRole(for station: Station, plans: [RideStopPlan]) -> StopRole {
        var best = StopRole.none
        for stopIndex in station.stopIndices {
            for plan in plans {
                let candidate = role(for: stopIndex, in: plan)
                if candidate.priority > best.priority {
                    best = candidate
                }
            }
        }
        return best
    }
}

enum StationLayout {
    /// Rail-like modes are always displayed: metro, rail, funicular and tram.
    static func isRailLikeMode(_ mode: TransitMode) -> Bool {
        switch mode {
        case .metro, .rail, .funicular, .tram: return true
        case .bus, .trolleybus, .ferry: return false
        }
    }

    /// Surface bus modes whose individual stops only appear when the rider has
    /// chosen that line. Trams are deliberately not included: their stops are
    /// rail-like stations and are always visible.
    static func isBusStopMode(_ mode: TransitMode) -> Bool {
        switch mode {
        case .bus, .trolleybus: return true
        case .tram, .metro, .rail, .funicular, .ferry: return false
        }
    }

    /// Groups rail stops whose coordinates lie within `tolerance` of each
    /// other into stations. Only rail-like stops are grouped: a bus stop at
    /// the same corner stays an individual bus stop and never inherits a
    /// station ring.
    static func stations(in data: StationData, tolerance: CLLocationDistance = 60) -> [Station] {
        let railStopIndices = data.stops.indices.filter { stopIndex in
            data.routeIndices(for: stopIndex).contains {
                isRailLikeMode(data.routes[$0].mode)
            }
        }
        guard !railStopIndices.isEmpty else { return [] }

        var parent = Array(0..<data.stops.count)

        func findRoot(_ value: Int) -> Int {
            var root = value
            while parent[root] != root {
                root = parent[root]
            }
            var current = value
            while parent[current] != current {
                let next = parent[current]
                parent[current] = root
                current = next
            }
            return root
        }

        func join(_ a: Int, _ b: Int) {
            let rootA = findRoot(a)
            let rootB = findRoot(b)
            if rootA != rootB {
                parent[rootA] = rootB
            }
        }

        for offset in railStopIndices.indices {
            let a = railStopIndices[offset]
            for later in railStopIndices.index(after: offset)..<railStopIndices.endIndex {
                let b = railStopIndices[later]
                if distance(data.stops[a].coordinate, data.stops[b].coordinate) <= tolerance {
                    join(a, b)
                }
            }
        }

        var groups: [Int: [Int]] = [:]
        for stopIndex in railStopIndices {
            groups[findRoot(stopIndex), default: []].append(stopIndex)
        }

        return groups.values
            .map { $0.sorted() }
            .sorted { ($0.first ?? 0) < ($1.first ?? 0) }
            .map { indices in
                var latitudeSum = 0.0
                var longitudeSum = 0.0
                for index in indices {
                    latitudeSum += data.stops[index].latitude
                    longitudeSum += data.stops[index].longitude
                }
                let coordinate = CLLocationCoordinate2D(
                    latitude: latitudeSum / Double(indices.count),
                    longitude: longitudeSum / Double(indices.count)
                )
                return Station(
                    id: "station-\(indices.first ?? 0)",
                    coordinate: coordinate,
                    stopIndices: indices,
                    lines: lines(for: indices, in: data)
                )
            }
    }

    /// Rail lines serving any stop of the given stop indices, sorted by mode
    /// and then line name.
    static func lines(for stopIndices: [Int], in data: StationData) -> [StationLine] {
        let routeIndices = Set(stopIndices.flatMap { data.routeIndices(for: $0) })
            .filter { data.routes.indices.contains($0) && isRailLikeMode(data.routes[$0].mode) }

        return routeIndices
            .map { index in
                let route = data.routes[index]
                return StationLine(
                    routeIndex: index,
                    shortName: route.shortName,
                    mode: route.mode,
                    color: RouteColor.forRoute(route)
                )
            }
            .sorted { lhs, rhs in
                let leftOrder = modeOrder(lhs.mode)
                let rightOrder = modeOrder(rhs.mode)
                if leftOrder != rightOrder { return leftOrder < rightOrder }
                return lhs.shortName.localizedStandardCompare(rhs.shortName) == .orderedAscending
            }
    }

    static func modeOrder(_ mode: TransitMode) -> Int {
        switch mode {
        case .metro: return 0
        case .rail: return 1
        case .funicular: return 2
        case .tram: return 3
        case .bus, .trolleybus, .ferry: return 4
        }
    }

    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        let from = CLLocation(latitude: a.latitude, longitude: a.longitude)
        let to = CLLocation(latitude: b.latitude, longitude: b.longitude)
        return from.distance(from: to)
    }
}

// MARK: - Store-backed index

/// Builds station data from a `TransitStore` once and answers per-stop queries.
final class StationIndex {
    let data: StationData
    let stations: [Station]
    /// Precomputed importance score for each station, in the same order.
    let importance: [StationImportance]
    private let stationRouteIndices: [Set<Int>]
    /// Coarse 0.01° grid (roughly 1.1 km) so visible-region diffs never scan
    /// every station on every camera frame.
    private struct StationCell: Hashable {
        let latitude: Int
        let longitude: Int
    }
    private static let stationCellSize = 0.01
    private let stationGrid: [StationCell: [Int]]
    private let minStationLatCell: Int
    private let maxStationLatCell: Int
    private let minStationLonCell: Int
    private let maxStationLonCell: Int

    /// stop index → station index, or -1 when the stop is not a rail stop.
    private let stopStationIndex: [Int]

    init(store: TransitStore) {
        let data = StationData(
            stops: store.stops,
            routes: store.routes,
            routeIndicesByStop: store.routeIndicesByStop
        )
        self.data = data
        let stations = StationLayout.stations(in: data)
        self.stations = stations
        self.stationRouteIndices = stations.map { Set($0.lines.map(\.routeIndex)) }

        var mapping = Array(repeating: -1, count: store.stops.count)
        for (stationIndex, station) in stations.enumerated() {
            for stopIndex in station.stopIndices {
                mapping[stopIndex] = stationIndex
            }
        }
        self.stopStationIndex = mapping

        var grid: [StationCell: [Int]] = [:]
        for (stationIndex, station) in stations.enumerated() {
            let cell = StationCell(
                latitude: Int(floor(station.coordinate.latitude / Self.stationCellSize)),
                longitude: Int(floor(station.coordinate.longitude / Self.stationCellSize))
            )
            grid[cell, default: []].append(stationIndex)
        }
        self.stationGrid = grid
        self.minStationLatCell = grid.keys.map(\.latitude).min() ?? 0
        self.maxStationLatCell = grid.keys.map(\.latitude).max() ?? 0
        self.minStationLonCell = grid.keys.map(\.longitude).min() ?? 0
        self.maxStationLonCell = grid.keys.map(\.longitude).max() ?? 0

        // Terminal stops: first or last stop of any rail-like direction.
        // Computed once here instead of walking the timetable on camera moves.
        var terminalStopIndices = Set<Int>()
        for (routeIndex, route) in store.routes.enumerated() where StationLayout.isRailLikeMode(route.mode) {
            for direction in store.directions(for: routeIndex) {
                if let first = direction.stopIndices.first { terminalStopIndices.insert(first) }
                if let last = direction.stopIndices.last { terminalStopIndices.insert(last) }
            }
        }
        self.importance = stations.map { station in
            let names = station.stopIndices.compactMap { stopIndex -> String? in
                data.stops.indices.contains(stopIndex) ? data.stops[stopIndex].name : nil
            }
            let isTerminal = station.stopIndices.contains { terminalStopIndices.contains($0) }
            let modes = Set(station.lines.map(\.mode))
            let isCentral = StationImportancePolicy.isCentral(names: names, modes: modes)
            return StationImportancePolicy.importance(
                lines: station.lines,
                isTerminal: isTerminal,
                isCentral: isCentral
            )
        }
    }

    func importance(forStation stationIndex: Int) -> StationImportance {
        importance.indices.contains(stationIndex)
            ? importance[stationIndex]
            : StationImportancePolicy.importance(lines: [], isTerminal: false, isCentral: false)
    }

    func station(for stopIndex: Int) -> Station? {
        guard stopStationIndex.indices.contains(stopIndex) else { return nil }
        let index = stopStationIndex[stopIndex]
        guard stations.indices.contains(index) else { return nil }
        return stations[index]
    }

    func stationIndex(for stopIndex: Int) -> Int? {
        guard stopStationIndex.indices.contains(stopIndex) else { return nil }
        let index = stopStationIndex[stopIndex]
        return stations.indices.contains(index) ? index : nil
    }

    func routeIndices(forStation stationIndex: Int) -> Set<Int> {
        stationRouteIndices.indices.contains(stationIndex) ? stationRouteIndices[stationIndex] : []
    }

    /// Station indices whose coordinates lie inside the given latitude and
    /// longitude bounds, using the prebuilt grid instead of a full scan.
    func stationIndices(
        minLatitude: Double,
        maxLatitude: Double,
        minLongitude: Double,
        maxLongitude: Double
    ) -> [Int] {
        let minLatCell = Int(floor(minLatitude / Self.stationCellSize))
        let maxLatCell = Int(floor(maxLatitude / Self.stationCellSize))
        let minLonCell = Int(floor(minLongitude / Self.stationCellSize))
        let maxLonCell = Int(floor(maxLongitude / Self.stationCellSize))
        guard maxLatCell >= minLatCell, maxLonCell >= minLonCell else { return [] }

        // Clamp the query to the populated grid bounds. At launch MapKit can
        // briefly report a world-sized region; iterating 18,000 × 36,000 empty
        // cells there pinned the main thread for seconds.
        let lowerLat = max(minLatCell, minStationLatCell)
        let upperLat = min(maxLatCell, maxStationLatCell)
        let lowerLon = max(minLonCell, minStationLonCell)
        let upperLon = min(maxLonCell, maxStationLonCell)
        guard lowerLat <= upperLat, lowerLon <= upperLon else { return [] }
        let latRange = lowerLat...upperLat
        let lonRange = lowerLon...upperLon

        var result: [Int] = []
        for latitudeCell in latRange {
            for longitudeCell in lonRange {
                let cell = StationCell(latitude: latitudeCell, longitude: longitudeCell)
                guard let indices = stationGrid[cell] else { continue }
                for stationIndex in indices {
                    let coordinate = stations[stationIndex].coordinate
                    if coordinate.latitude >= minLatitude, coordinate.latitude <= maxLatitude,
                       coordinate.longitude >= minLongitude, coordinate.longitude <= maxLongitude {
                        result.append(stationIndex)
                    }
                }
            }
        }
        return result.sorted()
    }

    func isRailStop(_ stopIndex: Int) -> Bool {
        stationIndex(for: stopIndex) != nil
    }
}
