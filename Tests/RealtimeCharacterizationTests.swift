import Testing
import Foundation
import CoreLocation
@testable import HowToGo

/// Characterization tests for the realtime polling/vehicle matching seam
/// before the vehicle rebuild, journey append, next-arrival and rerank-key
/// logic moves into `RealtimeCoordinator`.
@Suite("Realtime vehicle glue characterization")
@MainActor
struct RealtimeCharacterizationTests {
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

    private func coordinator(with snapshot: ANMRealtimeSnapshot) async -> RealtimeCoordinator {
        let coordinator = RealtimeCoordinator(interval: 15) { snapshot }
        var finished = false
        _ = coordinator.pollIfNeeded(
            now: Date(),
            isSceneActive: true,
            isRiding: false,
            rerankKey: { _ in 1 },
            onFinish: { _ in finished = true }
        )
        for _ in 0..<200 {
            if finished { break }
            await Task.yield()
        }
        return coordinator
    }

    @Test("Reranking keeps existing row order and the selected journey identity")
    func rerankPreservesRows() throws {
        let model = AppModel(preview: true)
        let ids = model.transitJourneys.map(\.id)
        let selectedID = try #require(model.selectedJourney?.id)
        #expect(!ids.isEmpty)

        model.rerankTransitJourneys()

        #expect(model.transitJourneys.map(\.id) == ids)
        #expect(model.selectedJourney?.id == selectedID)
    }

    @Test("Without a realtime snapshot no live bus arrival is claimed")
    func noLiveArrivalWithoutSnapshot() throws {
        let model = AppModel(preview: true)
        let journey = try #require(model.selectedJourney)
        let ride = try #require(journey.rideLegs.first)

        #expect(model.liveArrival(forJourney: journey) == nil)
        #expect(model.liveArrival(for: ride) == nil)
    }

    @Test("A move-suggestion rerank still keeps every option and the selected id")
    func rerankMoveTopKeepsOptions() throws {
        let model = AppModel(preview: true)
        let ids = Set(model.transitJourneys.map(\.id))
        let selectedID = try #require(model.selectedJourney?.id)

        model.rerankTransitJourneys(moveSuggestionToTop: true)

        #expect(Set(model.transitJourneys.map(\.id)) == ids)
        #expect(model.selectedJourney?.id == selectedID)
    }

    @Test("Preview model exposes its simulated vehicles, live feed status and next arrival")
    func previewRealtimeState() throws {
        let model = AppModel(preview: true)
        #expect(model.vehicles.map(\.id) == ["preview-1", "preview-2"])
        #expect(model.vehicles.allSatisfy { $0.isRealtime })
        if case .live = model.feedStatus {
            // Expected.
        } else {
            Issue.record("Preview feed status should be live, got \(model.feedStatus)")
        }
        #expect(try #require(model.nextArrivalDate) > Date())
    }

    @Test("A fresh feed with no bus on the focused direction falls back to moving timetable vehicles")
    func freshFeedWithoutFocusedBusUsesTimetableVehicles() async throws {
        let store = Self.bundledStore
        let routeIndex = try #require(store.routes.firstIndex { $0.id == "ANM:4066" })
        let route = try #require(store.route(at: routeIndex))
        let direction = try #require(store.directions(for: routeIndex).first { $0.direction == 1 })
        let current = try #require(
            TransitClock.calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))
        )
        #expect(TransitClock.dayMask(for: current) == 1)
        #expect(!store.activeTrips(routeIndex: routeIndex, direction: 1, at: 43200, mask: 1).isEmpty)

        let opposite = RealtimeVehicle(
            id: "opposite-bus",
            routeID: "4066",
            direction: 0,
            coordinate: CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25),
            bearing: nil,
            label: "R2",
            tripID: nil,
            timestamp: Date(),
            currentStopSequence: 1,
            currentStatus: nil,
            currentStopID: nil
        )
        let snapshot = ANMRealtimeSnapshot(
            vehicles: [opposite],
            stopUpdates: [:],
            fetchedAt: Date()
        )
        let coordinator = await coordinator(with: snapshot)
        coordinator.rebuildVehicles(
            store: store,
            route: route,
            routeIndex: routeIndex,
            direction: direction,
            current: current
        )

        #expect(!coordinator.vehicles.isEmpty)
        #expect(coordinator.vehicles.allSatisfy { !$0.isRealtime })
        #expect(coordinator.vehicles.allSatisfy { $0.id.hasPrefix("sched-") })
        #expect(coordinator.vehicles.allSatisfy {
            $0.routeIndex == routeIndex && $0.direction == direction.direction
        })
        if case .live = coordinator.feedStatus {
            // The feed itself is still fresh; only the vehicles are estimates.
        } else {
            Issue.record("Fresh feed with no focused bus should stay live, got \(coordinator.feedStatus)")
        }

        let before = Dictionary(uniqueKeysWithValues: coordinator.vehicles.map { ($0.id, $0.coordinate) })
        coordinator.rebuildVehicles(
            store: store,
            route: route,
            routeIndex: routeIndex,
            direction: direction,
            current: current.addingTimeInterval(180)
        )
        let moved = coordinator.vehicles.contains { vehicle in
            guard let old = before[vehicle.id] else { return false }
            return abs(old.latitude - vehicle.coordinate.latitude) > 0.00001
                || abs(old.longitude - vehicle.coordinate.longitude) > 0.00001
        }
        #expect(moved, "timetable estimates should move between refresh ticks")
    }

    @Test("Journey live buses include both directions and buses past boarding, but not other lines")
    func journeyAppendKeepsLiveBusesOnPickedRoute() async throws {
        let store = Self.bundledStore
        let routeIndex = try #require(store.routes.firstIndex { $0.id == "ANM:4066" })
        let direction = try #require(store.directions(for: routeIndex).first { $0.direction == 1 })
        let active = try #require(
            store.activeTrips(routeIndex: routeIndex, direction: 1, at: 43200, mask: 1).first
        )
        let coordinate = try #require(store.position(of: active, at: 43200))
        let boardingStopIndex = try #require(active.stops.first?.stopIndex)
        let alightingStopIndex = try #require(active.stops.last?.stopIndex)
        let start = Date(timeIntervalSince1970: 1_797_240_000)
        let leg = TransitJourneyLeg.ride(
            id: "ride-r2",
            routeIndex: routeIndex,
            direction: 1,
            boardingStopIndex: boardingStopIndex,
            alightingStopIndex: alightingStopIndex,
            departure: start,
            arrival: start.addingTimeInterval(600),
            minutes: 10,
            stopCount: active.stops.count - 1,
            routeShortName: "R2",
            headsign: direction.headsign,
            mode: .bus,
            coordinates: []
        )
        let journey = TransitJourney(
            id: "r2-journey",
            legs: [leg],
            departure: start,
            arrival: start.addingTimeInterval(600),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        let now = Date()
        let passed = RealtimeVehicle(
            id: "past",
            routeID: "4066",
            direction: 1,
            coordinate: coordinate,
            bearing: nil,
            label: "past",
            tripID: active.externalID,
            timestamp: now,
            currentStopSequence: min(8, active.stops.count),
            currentStatus: nil,
            currentStopID: nil
        )
        let opposite = RealtimeVehicle(
            id: "opposite",
            routeID: "4066",
            direction: 0,
            coordinate: coordinate,
            bearing: nil,
            label: "opposite",
            tripID: nil,
            timestamp: now,
            currentStopSequence: nil,
            currentStatus: nil,
            currentStopID: nil
        )
        let otherLine = RealtimeVehicle(
            id: "other",
            routeID: "9999",
            direction: 1,
            coordinate: coordinate,
            bearing: nil,
            label: "other",
            tripID: nil,
            timestamp: now,
            currentStopSequence: nil,
            currentStatus: nil,
            currentStopID: nil
        )
        let snapshot = ANMRealtimeSnapshot(
            vehicles: [passed, opposite, otherLine],
            stopUpdates: [:],
            fetchedAt: now
        )
        let coordinator = await coordinator(with: snapshot)
        coordinator.appendJourneyVehicles(
            store: store,
            journey: journey,
            isRiding: false,
            focusedLeg: leg
        )

        #expect(coordinator.vehicles.map(\.id) == ["live-past", "live-opposite"])
        #expect(coordinator.vehicles.map(\.direction) == [1, 0])
        #expect(coordinator.vehicles.allSatisfy { $0.isRealtime })
        let scoped = JourneyMapScope.vehicles(coordinator.vehicles, for: journey)
        #expect(scoped.map(\.id) == ["live-past", "live-opposite"])
    }

    @Test("Clearing the selection drops vehicles, next arrival and live feed status")
    func clearSelectionResetsRealtimeState() {
        let model = AppModel(preview: true)
        model.clearSelection()
        #expect(model.vehicles.isEmpty)
        #expect(model.nextArrivalDate == nil)
        #expect(model.feedStatus == .none)
        #expect(model.selectedRouteIndex == nil)
    }
}
