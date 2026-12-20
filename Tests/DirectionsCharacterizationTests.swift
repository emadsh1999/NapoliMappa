import Testing
import Foundation
import CoreLocation
@testable import HowToGo

/// Characterization tests for the directions/planning seam before planning
/// requests, walking refinement, ranking and overlay building move into
/// `DirectionsCoordinator`.
@Suite("Directions planning characterization")
@MainActor
struct DirectionsCharacterizationTests {
    private func makeJourney(
        id: String,
        legs: [TransitJourneyLeg],
        departure: Date,
        arrival: Date
    ) -> TransitJourney {
        TransitJourney(
            id: id,
            legs: legs,
            departure: departure,
            arrival: arrival,
            totalMinutes: max(1, Int(arrival.timeIntervalSince(departure) / 60)),
            walkMinutes: legs.filter { $0.kind == .walk }.reduce(0) { $0 + $1.minutes },
            waitMinutes: 0,
            transferCount: max(0, legs.filter { $0.kind == .ride }.count - 1),
            transfers: []
        )
    }

    private func makeRideJourney(_ model: AppModel, id: String) throws -> TransitJourney {
        let store = model.store
        for routeIndex in store.routes.indices {
            guard let direction = store.directions(for: routeIndex)
                .first(where: { $0.stopIndices.count >= 4 }) else { continue }
            let stops = direction.stopIndices
            let now = Date()
            let ride = TransitJourneyLeg.ride(
                id: "\(id)-ride",
                routeIndex: routeIndex,
                direction: direction.direction,
                boardingStopIndex: stops[0],
                alightingStopIndex: stops[3],
                departure: now.addingTimeInterval(300),
                arrival: now.addingTimeInterval(900),
                minutes: 10,
                stopCount: 3,
                routeShortName: store.route(at: routeIndex)?.shortName ?? "",
                headsign: direction.headsign,
                mode: store.route(at: routeIndex)?.mode ?? .bus,
                coordinates: []
            )
            return makeJourney(
                id: id,
                legs: [ride],
                departure: now.addingTimeInterval(300),
                arrival: now.addingTimeInterval(900)
            )
        }
        throw TestFixtureError.noRoute
    }

    private func makeTwoRideJourney(_ model: AppModel, id: String) throws -> TransitJourney {
        let store = model.store
        for routeIndex in store.routes.indices {
            guard let direction = store.directions(for: routeIndex)
                .first(where: { $0.stopIndices.count >= 4 }) else { continue }
            let stops = direction.stopIndices
            let now = Date()
            let first = TransitJourneyLeg.ride(
                id: "\(id)-ride-1",
                routeIndex: routeIndex,
                direction: direction.direction,
                boardingStopIndex: stops[0],
                alightingStopIndex: stops[1],
                departure: now.addingTimeInterval(120),
                arrival: now.addingTimeInterval(420),
                minutes: 5,
                stopCount: 1,
                routeShortName: store.route(at: routeIndex)?.shortName ?? "",
                headsign: direction.headsign,
                mode: store.route(at: routeIndex)?.mode ?? .bus,
                coordinates: []
            )
            let second = TransitJourneyLeg.ride(
                id: "\(id)-ride-2",
                routeIndex: routeIndex,
                direction: direction.direction,
                boardingStopIndex: stops[1],
                alightingStopIndex: stops[3],
                departure: now.addingTimeInterval(600),
                arrival: now.addingTimeInterval(1_200),
                minutes: 10,
                stopCount: 2,
                routeShortName: store.route(at: routeIndex)?.shortName ?? "",
                headsign: direction.headsign,
                mode: store.route(at: routeIndex)?.mode ?? .bus,
                coordinates: []
            )
            return makeJourney(
                id: id,
                legs: [first, second],
                departure: now.addingTimeInterval(120),
                arrival: now.addingTimeInterval(1_200)
            )
        }
        throw TestFixtureError.noRoute
    }

    private enum TestFixtureError: Error {
        case noRoute
    }

    @Test("Preview exposes a selected journey and its overlay")
    func previewDirectionsState() throws {
        let model = AppModel(preview: true)
        let journey = try #require(model.selectedJourney)
        #expect(model.directionsMode == .transit)
        #expect(!model.transitJourneys.isEmpty)
        #expect(model.selectedRoutePlan == nil)
        let overlay = try #require(model.directionsOverlay)
        #expect(overlay.id.hasPrefix(JourneyOverlayBuilder.overlayPrefix(journeyID: journey.id)))
        let ride = try #require(journey.rideLegs.first)
        #expect(model.walkingLegState(ride) == .idle)
        let expectedFocus = journey.rideLegs.first(where: { $0.id == model.focusedLegID })
            ?? journey.rideLegs.first
        #expect(model.focusedLeg?.id == expectedFocus?.id)
    }

    @Test("Selecting a route plan installs its overlay and clears the transit selection")
    func selectRoutePlanClearsTransitState() throws {
        let model = AppModel(preview: true)
        model.isShowingDirections = true
        let beforeFocus = model.mapFocusToken
        let plan = RoutePlan(
            id: "char-plan",
            mode: .car,
            distanceMeters: 1_200,
            durationMinutes: 5,
            coordinates: [
                CLLocationCoordinate2D(latitude: 40.83, longitude: 14.24),
                CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25)
            ],
            steps: [],
            isEstimate: false
        )

        model.selectRoutePlan(plan)

        #expect(model.selectedRoutePlan?.id == plan.id)
        #expect(model.selectedJourney == nil)
        #expect(model.transitJourneys.isEmpty)
        #expect(model.focusedLegID == nil)
        #expect(model.selectedRouteIndex == nil)
        #expect(model.selectedDirectionID == nil)
        #expect(model.selectedStopIndex == nil)
        #expect(model.trackedDestinationIndex == nil)
        #expect(model.vehicles.isEmpty)
        #expect(model.nextArrivalDate == nil)
        #expect(model.feedStatus == .none)
        #expect(!model.isShowingDirections)
        #expect(model.mapFocusToken == beforeFocus + 1)
        let overlay = try #require(model.directionsOverlay)
        #expect(overlay.id == "plan-char-plan")
        #expect(overlay.segments.first?.style == OverlayStyle.car)
    }

    @Test("Previewing a journey focuses its first ride and rebuilds the overlay")
    func previewJourneyFocusesFirstRide() throws {
        let model = AppModel(preview: true)
        let journey = try makeRideJourney(model, id: "char-preview")
        let beforeFocus = model.mapFocusToken
        let ride = try #require(journey.rideLegs.first)

        model.previewJourney(journey)

        #expect(model.selectedJourney?.id == journey.id)
        #expect(model.selectedRoutePlan == nil)
        #expect(model.routePlans.isEmpty)
        #expect(model.focusedLegID == ride.id)
        #expect(model.selectedRouteIndex == ride.routeIndex)
        #expect(model.selectedDirectionID == "\(try #require(ride.routeIndex))-\(try #require(ride.direction))")
        #expect(model.selectedStopIndex == ride.boardingStopIndex)
        #expect(model.trackedDestinationIndex == ride.alightingStopIndex)
        #expect(model.mapFocusToken == beforeFocus + 1)
        let overlay = try #require(model.directionsOverlay)
        #expect(overlay.id.contains(journey.id))
        #expect(overlay.id.contains(ride.id))

        let token = model.mapFocusToken
        model.selectJourney(journey)
        #expect(model.mapFocusToken == token)
    }

    @Test("Focusing the second ride leg updates focus fields and the overlay")
    func focusLegUpdatesOverlay() throws {
        let model = AppModel(preview: true)
        let journey = try makeTwoRideJourney(model, id: "char-two")
        model.previewJourney(journey)
        let second = try #require(journey.rideLegs.last)
        let firstOverlayID = try #require(model.directionsOverlay?.id)

        model.focusLeg(second)

        #expect(model.focusedLegID == second.id)
        #expect(model.selectedRouteIndex == second.routeIndex)
        #expect(model.selectedStopIndex == second.boardingStopIndex)
        #expect(model.trackedDestinationIndex == second.alightingStopIndex)
        let overlay = try #require(model.directionsOverlay)
        #expect(overlay.id != firstOverlayID)
        #expect(overlay.id.contains(second.id))

        let walk = TransitJourneyLeg.walk(
            id: "char-walk",
            from: CLLocationCoordinate2D(latitude: 40.83, longitude: 14.24),
            to: CLLocationCoordinate2D(latitude: 40.831, longitude: 14.241),
            minutes: 2,
            title: "Walk"
        )
        model.focusLeg(walk)
        #expect(model.focusedLegID == second.id)
    }

    @Test("Planning transit directions fills the list and previews a journey")
    func planTransitDirections() async throws {
        let model = AppModel(preview: true)
        let destination = try #require(model.destinationPlace)
        model.destinationPlace = destination
        model.transitJourneys = []
        model.selectedJourney = nil
        model.directionsOverlay = nil
        model.isPlanningDirections = false

        model.planDirections()
        #expect(model.isPlanningDirections)
        for _ in 0..<200 where model.isPlanningDirections {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!model.isPlanningDirections)
        #expect(model.directionsError == nil)
        let journey = try #require(model.selectedJourney)
        #expect(!model.transitJourneys.isEmpty)
        #expect(model.transitJourneys.contains { $0.id == journey.id })
        #expect(model.focusedLegID == journey.rideLegs.first?.id)
        let overlay = try #require(model.directionsOverlay)
        #expect(overlay.id.hasPrefix(JourneyOverlayBuilder.overlayPrefix(journeyID: journey.id)))
    }

    @Test("Applying and clearing a route selection resets directions and selection fields")
    func applyAndClearSelection() throws {
        let model = AppModel(preview: true)
        let store = model.store
        let routeIndex = try #require(store.routes.indices.first)
        let direction = try #require(store.directions(for: routeIndex).first(where: { $0.stopIndices.count >= 2 }))
        let stop = direction.stopIndices[0]
        let destination = direction.stopIndices[1]

        model.applySelection(
            routeIndex: routeIndex,
            directionID: direction.id,
            stopIndex: stop,
            destinationStopIndex: destination
        )

        #expect(model.searchedPlace == nil)
        #expect(model.destinationPlace == nil)
        #expect(model.transitJourneys.isEmpty)
        #expect(model.routePlans.isEmpty)
        #expect(model.selectedJourney == nil)
        #expect(model.selectedRoutePlan == nil)
        #expect(model.focusedLegID == nil)
        #expect(model.directionsOverlay == nil)
        #expect(model.directionsError == nil)
        #expect(model.selectedRouteIndex == routeIndex)
        #expect(model.selectedDirectionID == direction.id)
        #expect(model.selectedStopIndex == stop)
        #expect(model.trackedDestinationIndex == destination)

        model.clearSelection()

        #expect(model.selectedRouteIndex == nil)
        #expect(model.selectedDirectionID == nil)
        #expect(model.selectedStopIndex == nil)
        #expect(model.trackedDestinationIndex == nil)
        #expect(model.focusedLegID == nil)
        #expect(model.feedStatus == .none)
    }
}
