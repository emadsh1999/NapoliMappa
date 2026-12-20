import CoreLocation

/// The complete set of stop annotations for the current map state. It is
/// deliberately independent of live vehicles and the clock so a 15-second
/// vehicle poll produces an equal plan and never rebuilds the annotations.
struct MapStopPlan: Equatable {
    struct StationEntry: Equatable {
        let stationIndex: Int
        let role: StopRole
        let isSelected: Bool
        let ringColors: [RouteColor]
        /// The lines shown for this station: every serving line on the base
        /// map, or only the picked journey's line(s) while a journey is active.
        let lines: [StationLine]
        let mode: TransitMode?
        let modeSymbol: String
        let modeName: String
        let importance: StationImportance
        /// True for every station on the picked journey's rail leg(s), so it
        /// stays visible regardless of the base-map importance threshold.
        let isOnPickedRoute: Bool
    }

    struct BusEntry: Equatable {
        let stopIndex: Int
        let routeIndex: Int
        let layer: StopLayer
        let role: StopRole
        let color: RouteColor
        let lineName: String
        let isFocused: Bool
    }

    struct TransferEntry: Equatable {
        let id: String
        let latitude: Double
        let longitude: Double
        let minutes: Int
    }

    let stations: [StationEntry]
    let busStops: [BusEntry]
    let transfers: [TransferEntry]

    static let empty = MapStopPlan(stations: [], busStops: [], transfers: [])
}

enum StopPlanBuilder {
    /// Builds the map's stop plan from the model's current selection. Rail
    /// stations are present on the base map, or limited to the picked
    /// journey's rail legs while a journey is active; bus stops appear only
    /// when a bus or trolleybus line is selected or part of the journey.
    static func makePlan(
        index: StationIndex,
        store: TransitStore,
        selectedRouteIndex: Int?,
        selectedDirection: RouteDirection?,
        journey: TransitJourney?,
        focusedLegID: String?,
        selectedStopIndex: Int?,
        trackedDestinationIndex: Int?
    ) -> MapStopPlan {
        let ridePlans = makeRidePlans(
            store: store,
            selectedRouteIndex: selectedRouteIndex,
            selectedDirection: selectedDirection,
            journey: journey,
            focusedLegID: focusedLegID,
            selectedStopIndex: selectedStopIndex,
            trackedDestinationIndex: trackedDestinationIndex
        )

        let busPlans = ridePlans.filter { plan in
            guard let route = store.route(at: plan.routeIndex) else { return false }
            return StationLayout.isBusStopMode(route.mode)
        }
        let busDisplay = StopSelectionPolicy.busStops(for: busPlans)

        let busEntries = busDisplay.values
            .compactMap { display -> MapStopPlan.BusEntry? in
                guard let route = store.route(at: display.routeIndex) else { return nil }
                return MapStopPlan.BusEntry(
                    stopIndex: display.stopIndex,
                    routeIndex: display.routeIndex,
                    layer: display.layer,
                    role: display.role,
                    color: RouteColor.forRoute(route),
                    lineName: route.shortName,
                    isFocused: display.isFocused
                )
            }
            .sorted { $0.stopIndex < $1.stopIndex }

        let selectedStopIndices: Set<Int>
        if journey != nil {
            // On a journey the selected stations are the endpoints of the
            // focused leg, not stale single-stop selection left over from the
            // picker before the itinerary was chosen.
            selectedStopIndices = Set(ridePlans.filter(\.isFocused).flatMap { plan in
                [plan.boardingStopIndex, plan.alightingStopIndex].compactMap { $0 }
            })
        } else {
            selectedStopIndices = Set([selectedStopIndex, trackedDestinationIndex].compactMap { $0 })
        }

        let stationEntries: [MapStopPlan.StationEntry]
        if let journey {
            // While a journey is picked, only the rail stations belonging to
            // its own ride legs are drawn, with the picked line(s) as rings
            // and labels. Other lines' stations stay off the map.
            let pickedRouteIndices = JourneyMapScope.railRouteIndices(for: journey, store: store)
            stationEntries = index.stations.enumerated().compactMap { position, station in
                let pickedLines = station.lines.filter {
                    pickedRouteIndices.contains($0.routeIndex)
                }
                guard !pickedLines.isEmpty else { return nil }
                return stationEntry(
                    position: position,
                    station: station,
                    lines: pickedLines,
                    role: StopSelectionPolicy.stationRole(for: station, plans: ridePlans),
                    isSelected: station.stopIndices.contains { selectedStopIndices.contains($0) },
                    importance: index.importance(forStation: position),
                    isOnPickedRoute: true
                )
            }
        } else {
            stationEntries = index.stations.enumerated().map { position, station in
                let role = StopSelectionPolicy.stationRole(for: station, plans: ridePlans)
                let isSelected = station.stopIndices.contains { selectedStopIndices.contains($0) }

                let journeyLineIndices = unique(ridePlans.compactMap { plan -> Int? in
                    guard let route = store.route(at: plan.routeIndex),
                          StationLayout.isRailLikeMode(route.mode),
                          station.stopIndices.contains(where: { plan.lineStopIndices.contains($0) }) else {
                        return nil
                    }
                    return plan.routeIndex
                })
                let ringRouteIndices = journeyLineIndices.isEmpty
                    ? station.lines.map(\.routeIndex)
                    : journeyLineIndices
                let ringColors = ringRouteIndices.compactMap { routeIndex -> RouteColor? in
                    guard let route = store.route(at: routeIndex) else { return nil }
                    return RouteColor.forRoute(route)
                }
                return stationEntry(
                    position: position,
                    station: station,
                    lines: station.lines,
                    ringColors: ringColors,
                    role: role,
                    isSelected: isSelected,
                    importance: index.importance(forStation: position),
                    isOnPickedRoute: false
                )
            }
        }

        return MapStopPlan(
            stations: stationEntries,
            busStops: busEntries,
            transfers: transferEntries(for: journey)
        )
    }

    private static func stationEntry(
        position: Int,
        station: Station,
        lines: [StationLine],
        ringColors: [RouteColor]? = nil,
        role: StopRole,
        isSelected: Bool,
        importance: StationImportance,
        isOnPickedRoute: Bool
    ) -> MapStopPlan.StationEntry {
        let modes = Set(lines.map(\.mode))
        let mode = modes.count == 1 ? modes.first : nil
        let presentation = modePresentation(for: mode, isInterchange: lines.count > 1)
        return MapStopPlan.StationEntry(
            stationIndex: position,
            role: role,
            isSelected: isSelected,
            ringColors: ringColors ?? lines.map(\.color),
            lines: lines,
            mode: mode,
            modeSymbol: presentation.symbol,
            modeName: presentation.name,
            importance: importance,
            isOnPickedRoute: isOnPickedRoute
        )
    }

    private static func makeRidePlans(
        store: TransitStore,
        selectedRouteIndex: Int?,
        selectedDirection: RouteDirection?,
        journey: TransitJourney?,
        focusedLegID: String?,
        selectedStopIndex: Int?,
        trackedDestinationIndex: Int?
    ) -> [RideStopPlan] {
        if let journey {
            let focusID = focusedLegID ?? journey.rideLegs.first?.id
            return journey.rideLegs.compactMap { leg in
                guard let routeIndex = leg.routeIndex,
                      let direction = leg.direction,
                      let line = store.directions(for: routeIndex).first(where: { $0.direction == direction }),
                      line.stopIndices.count >= 2 else {
                    return nil
                }
                return RideStopPlan(
                    routeIndex: routeIndex,
                    lineStopIndices: line.stopIndices,
                    boardingStopIndex: leg.boardingStopIndex,
                    alightingStopIndex: leg.alightingStopIndex,
                    isFocused: leg.id == focusID
                )
            }
        }

        guard let selectedDirection, selectedDirection.stopIndices.count >= 2 else { return [] }
        let routeIndex = selectedRouteIndex ?? selectedDirection.routeIndex
        return [
            RideStopPlan(
                routeIndex: routeIndex,
                lineStopIndices: selectedDirection.stopIndices,
                boardingStopIndex: selectedStopIndex,
                alightingStopIndex: trackedDestinationIndex,
                isFocused: true
            )
        ]
    }

    /// Labels only for a walk between two ride legs. Access and egress walks
    /// are already described by the journey card and would clutter the map.
    private static func transferEntries(for journey: TransitJourney?) -> [MapStopPlan.TransferEntry] {
        guard let journey else { return [] }
        var entries: [MapStopPlan.TransferEntry] = []
        for position in journey.legs.indices where position > 0 && position + 1 < journey.legs.count {
            let leg = journey.legs[position]
            guard leg.kind == .walk,
                  journey.legs[position - 1].kind == .ride,
                  journey.legs[position + 1].kind == .ride,
                  let coordinate = leg.coordinates[safe: leg.coordinates.count / 2] else {
                continue
            }
            entries.append(
                MapStopPlan.TransferEntry(
                    id: "transfer-\(leg.id)",
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    minutes: max(1, leg.minutes)
                )
            )
        }
        return entries.sorted { $0.id < $1.id }
    }

    private static func modePresentation(
        for mode: TransitMode?,
        isInterchange: Bool
    ) -> (symbol: String, name: String) {
        guard let mode else {
            return (isInterchange ? "arrow.triangle.swap" : "mappin", isInterchange ? "Interchange" : "Station")
        }
        switch mode {
        case .metro, .rail:
            return ("train.side.front.car", mode.displayName)
        case .funicular:
            return ("cablecar.fill", mode.displayName)
        case .tram:
            return ("tram.fill", mode.displayName)
        case .bus, .trolleybus, .ferry:
            return ("mappin", mode.displayName)
        }
    }

    private static func unique(_ values: [Int]) -> [Int] {
        var seen = Set<Int>()
        return values.filter { seen.insert($0).inserted }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
