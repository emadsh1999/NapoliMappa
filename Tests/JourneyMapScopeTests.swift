import Testing
import Foundation
import CoreLocation
@testable import HowToGo

@Suite("Picked journey map scope")
struct JourneyMapScopeTests {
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

    private let start = Date(timeIntervalSince1970: 1_797_240_000)

    private func leg(id: String, routeIndex: Int, direction: Int) -> TransitJourneyLeg {
        TransitJourneyLeg.ride(
            id: id,
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: 0,
            alightingStopIndex: 1,
            departure: start,
            arrival: start.addingTimeInterval(5 * 60),
            minutes: 5,
            stopCount: 1,
            routeShortName: "R\(routeIndex)",
            headsign: "Terminus",
            mode: .bus,
            coordinates: [
                CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25),
                CLLocationCoordinate2D(latitude: 40.85, longitude: 14.26)
            ]
        )
    }

    private func journey(legs: [TransitJourneyLeg]) -> TransitJourney {
        TransitJourney(
            id: "scope-journey",
            legs: legs,
            departure: start,
            arrival: start.addingTimeInterval(10 * 60),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
    }

    private func vehicle(id: String, routeIndex: Int, direction: Int) -> LiveVehicle {
        LiveVehicle(
            id: id,
            coordinate: CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25),
            bearing: nil,
            routeIndex: routeIndex,
            direction: direction,
            trip: nil,
            label: nil,
            isRealtime: true,
            currentStopSequence: nil
        )
    }

    @Test("Only vehicles on the picked journey's route lines stay on the map, in both directions")
    func vehiclesFollowPickedLegs() {
        let firstLeg = leg(id: "ride-1", routeIndex: 2, direction: 0)
        let secondLeg = leg(id: "ride-2", routeIndex: 5, direction: 1)
        let picked = journey(legs: [firstLeg, secondLeg])
        let vehicles = [
            vehicle(id: "picked-first", routeIndex: 2, direction: 0),
            vehicle(id: "opposite-direction", routeIndex: 2, direction: 1),
            vehicle(id: "picked-second", routeIndex: 5, direction: 1),
            vehicle(id: "other-line", routeIndex: 9, direction: 0)
        ]

        let kept = JourneyMapScope.vehicles(vehicles, for: picked)
        #expect(kept.map(\.id) == ["picked-first", "opposite-direction", "picked-second"])
        #expect(JourneyMapScope.vehicles(vehicles, for: nil).map(\.id) == vehicles.map(\.id))
    }

    @Test("Rail scope lists only the journey's rail-like legs, not buses or other lines")
    func railScopeFollowsPickedLegs() throws {
        let store = Self.bundledStore
        let railIndex = try #require(store.routes.firstIndex { $0.mode == .metro })
        let busIndex = try #require(store.routes.firstIndex { $0.mode == .bus })
        let picked = journey(legs: [
            leg(id: "ride-rail", routeIndex: railIndex, direction: 0),
            leg(id: "ride-bus", routeIndex: busIndex, direction: 0)
        ])

        #expect(JourneyMapScope.railRouteIndices(for: picked, store: store) == [railIndex])
    }
}
