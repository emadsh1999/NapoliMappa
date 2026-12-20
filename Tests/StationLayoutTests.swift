import Testing
import CoreLocation
@testable import HowToGo

@Suite("Station and stop selection")
struct StationLayoutTests {
    private static let fixtureStore: TransitStore = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try! TransitStore(contentsOf: url)
    }()

    private static let bundledStore: TransitStore = {
        if let url = Bundle.main.url(forResource: "napoli_transit", withExtension: "json"),
           let store = try? TransitStore(contentsOf: url) {
            return store
        }
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/napoli_transit.json")
        return try! TransitStore(contentsOf: url)
    }()

    // MARK: Mode classification

    @Test("Rail-like modes are always shown; only bus and trolleybus wait for a chosen line")
    func modeClassification() {
        for mode in [TransitMode.metro, .rail, .funicular, .tram] {
            #expect(StationLayout.isRailLikeMode(mode))
            #expect(!StationLayout.isBusStopMode(mode))
        }
        for mode in [TransitMode.bus, .trolleybus] {
            #expect(!StationLayout.isRailLikeMode(mode))
            #expect(StationLayout.isBusStopMode(mode))
        }
        #expect(!StationLayout.isRailLikeMode(.ferry))
        #expect(!StationLayout.isBusStopMode(.ferry))
    }

    // MARK: Pure stop selection

    @Test("Every stop of a chosen bus line is shown with boarding/alighting large, segment medium and outside faded")
    func busStopLayers() {
        let plan = RideStopPlan(
            routeIndex: 3,
            lineStopIndices: [10, 11, 12, 13, 14],
            boardingStopIndex: 11,
            alightingStopIndex: 13,
            isFocused: true
        )
        let stops = StopSelectionPolicy.busStops(for: [plan])

        #expect(stops.count == 5, "all stops of the chosen line must be present")
        #expect(stops[11]?.layer == .busLarge)
        #expect(stops[11]?.role == .boarding)
        #expect(stops[13]?.layer == .busLarge)
        #expect(stops[13]?.role == .alighting)
        #expect(stops[12]?.layer == .busMedium)
        #expect(stops[12]?.role == .inSegment)
        #expect(stops[10]?.layer == .busFaded)
        #expect(stops[10]?.role == .outside)
        #expect(stops[14]?.layer == .busFaded)
        #expect(stops[14]?.role == .outside)
        #expect(StopSelectionPolicy.busStops(for: []).isEmpty)
    }

    @Test("A stop outside the boarding-to-alighting span is faded even on the same line")
    func stopOutsideSegment() {
        let plan = RideStopPlan(
            routeIndex: 0,
            lineStopIndices: [1, 2, 3, 4],
            boardingStopIndex: 2,
            alightingStopIndex: 3,
            isFocused: true
        )
        #expect(StopSelectionPolicy.role(for: 1, in: plan) == .outside)
        #expect(StopSelectionPolicy.role(for: 2, in: plan) == .boarding)
        #expect(StopSelectionPolicy.role(for: 3, in: plan) == .alighting)
        #expect(StopSelectionPolicy.role(for: 4, in: plan) == .outside)
        #expect(StopSelectionPolicy.role(for: 99, in: plan) == .none)
    }

    @Test("Overlapping bus legs keep the most important role and focused colour")
    func overlappingLegs() {
        let faded = RideStopPlan(
            routeIndex: 1,
            lineStopIndices: [20, 21],
            boardingStopIndex: nil,
            alightingStopIndex: nil,
            isFocused: false
        )
        let focused = RideStopPlan(
            routeIndex: 2,
            lineStopIndices: [20, 21, 22],
            boardingStopIndex: 20,
            alightingStopIndex: 22,
            isFocused: true
        )
        let stops = StopSelectionPolicy.busStops(for: [faded, focused])
        #expect(stops[20]?.layer == .busLarge)
        #expect(stops[20]?.role == .boarding)
        #expect(stops[20]?.routeIndex == 2)
        #expect(stops[20]?.isFocused == true)
        #expect(stops[21]?.layer == .busMedium)
        #expect(stops[21]?.routeIndex == 2)
    }

    @Test("A station takes the strongest role of any of its member stops")
    func stationRole() {
        let station = Station(
            id: "station-test",
            coordinate: CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25),
            stopIndices: [2, 3],
            lines: []
        )
        let plan = RideStopPlan(
            routeIndex: 0,
            lineStopIndices: [1, 2, 3, 4],
            boardingStopIndex: 2,
            alightingStopIndex: 4,
            isFocused: true
        )
        #expect(StopSelectionPolicy.stationRole(for: station, plans: [plan]) == .boarding)
    }

    // MARK: Pure station grouping

    @Test("Rail stops at the same place form one multi-line station; bus stops stay separate")
    func stationGrouping() {
        let routes = [
            TransitRoute(id: "m1", shortName: "L1", longName: "Metro 1", mode: .metro, colorHex: "F8E414"),
            TransitRoute(id: "r2", shortName: "L2", longName: "Rail 2", mode: .rail, colorHex: "00843D"),
            TransitRoute(id: "b1", shortName: "201", longName: "Bus 201", mode: .bus, colorHex: nil),
            TransitRoute(id: "f1", shortName: "F1", longName: "Funicular", mode: .funicular, colorHex: "F89329")
        ]
        let stops = [
            Stop(id: "rail-a", name: "Dante", latitude: 40.8473, longitude: 14.2490),
            Stop(id: "rail-b", name: "Dante", latitude: 40.84735, longitude: 14.24905),
            Stop(id: "bus-a", name: "Dante bus", latitude: 40.84732, longitude: 14.24902),
            Stop(id: "rail-c", name: "Vanvitelli", latitude: 40.8444, longitude: 14.2360),
            Stop(id: "rail-d", name: "Vanvitelli", latitude: 40.84445, longitude: 14.23605)
        ]
        let data = StationData(
            stops: stops,
            routes: routes,
            routeIndicesByStop: [
                [0],
                [0, 1],
                [2],
                [3],
                [3]
            ]
        )
        let stations = StationLayout.stations(in: data)

        #expect(stations.count == 2)
        #expect(stations[0].stopIndices == [0, 1])
        #expect(stations[0].lineIDs == ["L1", "L2"])
        #expect(stations[0].primaryMode == nil)
        #expect(stations[1].stopIndices == [3, 4])
        #expect(stations[1].lineIDs == ["F1"])
        #expect(stations[1].primaryMode == .funicular)
    }

    // MARK: Plan builder with the small fixture

    @Test("A chosen bus line shows all its stops and no station circles when the feed has no rail")
    func fixtureBusPlan() throws {
        let store = Self.fixtureStore
        let index = StationIndex(store: store)
        let direction = try #require(store.directions(for: 0).first)
        let plan = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: 0,
            selectedDirection: direction,
            journey: nil,
            focusedLegID: nil,
            selectedStopIndex: direction.stopIndices.first,
            trackedDestinationIndex: direction.stopIndices.last
        )
        #expect(plan.stations.isEmpty)
        #expect(plan.busStops.count == direction.stopIndices.count)
        #expect(plan.busStops.first?.layer == .busLarge)
        #expect(plan.busStops.last?.layer == .busLarge)
        #expect(plan.busStops.allSatisfy { $0.lineName == "R1" })
    }

    @Test("No selection on a bus-only feed shows no bus stops")
    func fixtureNoSelection() {
        let store = Self.fixtureStore
        let plan = StopPlanBuilder.makePlan(
            index: StationIndex(store: store),
            store: store,
            selectedRouteIndex: nil,
            selectedDirection: nil,
            journey: nil,
            focusedLegID: nil,
            selectedStopIndex: nil,
            trackedDestinationIndex: nil
        )
        #expect(plan.stations.isEmpty)
        #expect(plan.busStops.isEmpty)
        #expect(plan.transfers.isEmpty)
    }

    @Test("A transfer walk between two ride legs produces one walk label at the path midpoint")
    func transferLabel() throws {
        let store = Self.fixtureStore
        let start = Date(timeIntervalSince1970: 1_797_240_000)
        let firstRide = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 3,
            departure: start,
            arrival: start.addingTimeInterval(5 * 60),
            minutes: 5,
            stopCount: 2,
            routeShortName: "R1",
            headsign: "Piazza A",
            mode: .bus,
            coordinates: [store.stops[1].coordinate, store.stops[3].coordinate]
        )
        let transfer = TransitJourneyLeg.walk(
            id: "transfer",
            from: store.stops[3].coordinate,
            to: store.stops[4].coordinate,
            minutes: 4,
            title: "Walk to next stop"
        )
        let secondRide = TransitJourneyLeg.ride(
            id: "ride-2",
            routeIndex: 1,
            direction: 0,
            boardingStopIndex: 4,
            alightingStopIndex: 5,
            departure: start.addingTimeInterval(12 * 60),
            arrival: start.addingTimeInterval(17 * 60),
            minutes: 5,
            stopCount: 2,
            routeShortName: "R2",
            headsign: "Piazza C",
            mode: .bus,
            coordinates: [store.stops[4].coordinate, store.stops[5].coordinate]
        )
        let journey = TransitJourney(
            id: "two-bus",
            legs: [firstRide, transfer, secondRide],
            departure: start,
            arrival: start.addingTimeInterval(17 * 60),
            totalMinutes: 17,
            walkMinutes: 4,
            waitMinutes: 3,
            transferCount: 1,
            transfers: [("R2", store.stops[4].name)]
        )
        let plan = StopPlanBuilder.makePlan(
            index: StationIndex(store: store),
            store: store,
            selectedRouteIndex: 0,
            selectedDirection: store.directions(for: 0).first,
            journey: journey,
            focusedLegID: "ride-1",
            selectedStopIndex: 1,
            trackedDestinationIndex: 3
        )
        #expect(plan.transfers.count == 1)
        #expect(plan.transfers.first?.id == "transfer-transfer")
        #expect(plan.transfers.first?.minutes == 4)
        #expect(plan.busStops.contains { $0.routeIndex == 0 && $0.layer == .busLarge })
        #expect(plan.busStops.contains { $0.routeIndex == 1 && $0.layer == .busLarge })
    }

    @Test("The stop plan ignores live timetable shifts so a poll does not rebuild it")
    func planIsStableAcrossPoll() throws {
        let store = Self.fixtureStore
        let index = StationIndex(store: store)
        let start = Date(timeIntervalSince1970: 1_797_240_000)
        let ride = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 3,
            departure: start,
            arrival: start.addingTimeInterval(5 * 60),
            minutes: 5,
            stopCount: 2,
            routeShortName: "R1",
            headsign: "Piazza A",
            mode: .bus,
            coordinates: [store.stops[1].coordinate, store.stops[3].coordinate]
        )
        let journey = TransitJourney(
            id: "stable",
            legs: [ride],
            departure: start,
            arrival: start.addingTimeInterval(5 * 60),
            totalMinutes: 5,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        let first = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: 0,
            selectedDirection: store.directions(for: 0).first,
            journey: journey,
            focusedLegID: "ride-1",
            selectedStopIndex: 1,
            trackedDestinationIndex: 3
        )
        let second = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: 0,
            selectedDirection: store.directions(for: 0).first,
            journey: journey.shifted(by: 60),
            focusedLegID: "ride-1",
            selectedStopIndex: 1,
            trackedDestinationIndex: 3
        )
        #expect(first == second)
    }

    // MARK: Bundled data

    @Test("Bundled rail stations are always present and Dante is a metro station")
    func bundledRailStations() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        #expect(index.stations.count > 100)

        let danteStop = try #require(store.stops.firstIndex { $0.name == "DANTE" })
        let dante = try #require(index.station(for: danteStop))
        #expect(dante.lineIDs.contains("L1"))
        #expect(dante.primaryMode == .metro)

        let emptyPlan = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: nil,
            selectedDirection: nil,
            journey: nil,
            focusedLegID: nil,
            selectedStopIndex: nil,
            trackedDestinationIndex: nil
        )
        #expect(emptyPlan.stations.count == index.stations.count)
        #expect(emptyPlan.busStops.isEmpty, "bus stops must stay hidden until a bus is chosen")
    }

    @Test("Choosing a bundled bus line shows every stop of its direction and no bus-only stops otherwise")
    func bundledBusLine() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        let routeIndex = try #require(store.routes.firstIndex { $0.mode == .bus })
        let direction = try #require(
            store.directions(for: routeIndex).max { $0.stopIndices.count < $1.stopIndices.count }
        )
        let boarding = try #require(direction.stopIndices.first)
        let alighting = try #require(direction.stopIndices.last)
        let plan = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: routeIndex,
            selectedDirection: direction,
            journey: nil,
            focusedLegID: nil,
            selectedStopIndex: boarding,
            trackedDestinationIndex: alighting
        )

        #expect(plan.busStops.count == direction.stopIndices.count)
        #expect(plan.busStops.first { $0.stopIndex == boarding }?.layer == .busLarge)
        #expect(plan.busStops.first { $0.stopIndex == alighting }?.layer == .busLarge)
        #expect(plan.busStops.contains { $0.layer == .busMedium })
        #expect(plan.busStops.allSatisfy { $0.routeIndex == routeIndex })
    }

    // MARK: Picked journey scope

    @Test("A picked rail journey shows only stations on its own line, coloured and labelled by that line")
    func journeyRailStationsOnly() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        let routeIndex = try #require(store.routes.firstIndex { $0.shortName == "L1" && $0.mode == .metro })
        let route = try #require(store.route(at: routeIndex))
        let direction = try #require(
            store.directions(for: routeIndex).max { $0.stopIndices.count < $1.stopIndices.count }
        )
        let boarding = try #require(direction.stopIndices.first)
        let alighting = try #require(direction.stopIndices.last)
        let start = Date(timeIntervalSince1970: 1_797_240_000)
        let ride = TransitJourneyLeg.ride(
            id: "ride-l1",
            routeIndex: routeIndex,
            direction: direction.direction,
            boardingStopIndex: boarding,
            alightingStopIndex: alighting,
            departure: start,
            arrival: start.addingTimeInterval(10 * 60),
            minutes: 10,
            stopCount: direction.stopIndices.count,
            routeShortName: route.shortName,
            headsign: "Piscinola",
            mode: route.mode,
            coordinates: [store.stops[boarding].coordinate, store.stops[alighting].coordinate]
        )
        let journey = TransitJourney(
            id: "picked-l1",
            legs: [ride],
            departure: start,
            arrival: start.addingTimeInterval(10 * 60),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        let expected = index.stations.enumerated().filter { _, station in
            station.lines.contains { $0.routeIndex == routeIndex }
        }.map(\.offset)

        let plan = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: routeIndex,
            selectedDirection: direction,
            journey: journey,
            focusedLegID: ride.id,
            selectedStopIndex: boarding,
            trackedDestinationIndex: alighting
        )

        #expect(!expected.isEmpty)
        #expect(expected.count < index.stations.count, "the fixture must have other lines' stations to hide")
        #expect(plan.stations.map(\.stationIndex) == expected)
        #expect(plan.stations.allSatisfy { entry in
            entry.lines.map(\.routeIndex) == [routeIndex]
                && entry.lines.map(\.shortName) == [route.shortName]
                && entry.ringColors == [RouteColor.forRoute(route)]
                && entry.isOnPickedRoute
        })
        let boardingStation = try #require(index.stationIndex(for: boarding))
        #expect(plan.stations.first { $0.stationIndex == boardingStation }?.role == .boarding)
        #expect(plan.busStops.isEmpty)
    }

    @Test("A picked bus journey hides every rail station and keeps only that bus line's stops")
    func journeyBusStopsOnly() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        let routeIndex = try #require(store.routes.firstIndex { $0.mode == .bus })
        let route = try #require(store.route(at: routeIndex))
        let direction = try #require(
            store.directions(for: routeIndex).max { $0.stopIndices.count < $1.stopIndices.count }
        )
        let boarding = try #require(direction.stopIndices.first)
        let alighting = try #require(direction.stopIndices.last)
        let start = Date(timeIntervalSince1970: 1_797_240_000)
        let ride = TransitJourneyLeg.ride(
            id: "ride-bus",
            routeIndex: routeIndex,
            direction: direction.direction,
            boardingStopIndex: boarding,
            alightingStopIndex: alighting,
            departure: start,
            arrival: start.addingTimeInterval(10 * 60),
            minutes: 10,
            stopCount: direction.stopIndices.count,
            routeShortName: route.shortName,
            headsign: "Terminus",
            mode: route.mode,
            coordinates: [store.stops[boarding].coordinate, store.stops[alighting].coordinate]
        )
        let journey = TransitJourney(
            id: "picked-bus",
            legs: [ride],
            departure: start,
            arrival: start.addingTimeInterval(10 * 60),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )

        let plan = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: routeIndex,
            selectedDirection: direction,
            journey: journey,
            focusedLegID: ride.id,
            selectedStopIndex: boarding,
            trackedDestinationIndex: alighting
        )

        #expect(plan.stations.isEmpty, "a bus journey must not draw every rail station in the city")
        #expect(!plan.busStops.isEmpty)
        #expect(plan.busStops.allSatisfy {
            $0.routeIndex == routeIndex && $0.lineName == route.shortName
        })
    }

    @Test("A mixed bus and rail journey keeps only the stations and stops of its picked legs")
    func journeyMixedLegsScope() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        let railIndex = try #require(store.routes.firstIndex { $0.shortName == "L1" && $0.mode == .metro })
        let busIndex = try #require(store.routes.firstIndex { $0.mode == .bus })
        let railRoute = try #require(store.route(at: railIndex))
        let busRoute = try #require(store.route(at: busIndex))
        let railDirection = try #require(store.directions(for: railIndex).first)
        let busDirection = try #require(store.directions(for: busIndex).first)
        let railBoarding = try #require(railDirection.stopIndices.first)
        let railAlighting = try #require(railDirection.stopIndices.last)
        let busBoarding = try #require(busDirection.stopIndices.first)
        let busAlighting = try #require(busDirection.stopIndices.last)
        let start = Date(timeIntervalSince1970: 1_797_240_000)
        let railLeg = TransitJourneyLeg.ride(
            id: "ride-rail",
            routeIndex: railIndex,
            direction: railDirection.direction,
            boardingStopIndex: railBoarding,
            alightingStopIndex: railAlighting,
            departure: start,
            arrival: start.addingTimeInterval(8 * 60),
            minutes: 8,
            stopCount: railDirection.stopIndices.count,
            routeShortName: railRoute.shortName,
            headsign: "Piscinola",
            mode: railRoute.mode,
            coordinates: [store.stops[railBoarding].coordinate, store.stops[railAlighting].coordinate]
        )
        let busLeg = TransitJourneyLeg.ride(
            id: "ride-bus",
            routeIndex: busIndex,
            direction: busDirection.direction,
            boardingStopIndex: busBoarding,
            alightingStopIndex: busAlighting,
            departure: start.addingTimeInterval(10 * 60),
            arrival: start.addingTimeInterval(20 * 60),
            minutes: 10,
            stopCount: busDirection.stopIndices.count,
            routeShortName: busRoute.shortName,
            headsign: "Terminus",
            mode: busRoute.mode,
            coordinates: [store.stops[busBoarding].coordinate, store.stops[busAlighting].coordinate]
        )
        let journey = TransitJourney(
            id: "picked-mixed",
            legs: [railLeg, busLeg],
            departure: start,
            arrival: start.addingTimeInterval(20 * 60),
            totalMinutes: 20,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )

        let plan = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: railIndex,
            selectedDirection: railDirection,
            journey: journey,
            focusedLegID: railLeg.id,
            selectedStopIndex: railBoarding,
            trackedDestinationIndex: railAlighting
        )

        #expect(plan.stations.allSatisfy { entry in
            entry.lines.allSatisfy { $0.routeIndex == railIndex }
        })
        #expect(plan.busStops.allSatisfy { $0.routeIndex == busIndex })
        #expect(!plan.stations.isEmpty)
        #expect(!plan.busStops.isEmpty)
    }
}
