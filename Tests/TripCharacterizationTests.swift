import Testing
import Foundation
import CoreLocation
@testable import HowToGo

@MainActor
private final class TripCharacterizationReminderCenter: TripReminderCenter {
    func requestAuthorization() async -> Bool { true }
    func add(_ request: TripReminderRequest) {}
    func removePending(ids: [String]) {}
    func removeDelivered(ids: [String]) {}
}

@MainActor
private final class TripCharacterizationActivitySink: TripLiveActivitySink {
    var isActive = false
    func start(
        attributes: TripActivityAttributes,
        state: TripActivityAttributes.ContentState,
        staleDate: Date
    ) {
        isActive = true
    }
    func update(state: TripActivityAttributes.ContentState, staleDate: Date) {}
    func finish(
        state: TripActivityAttributes.ContentState,
        staleDate: Date,
        dismissAt: Date
    ) {
        isActive = false
    }
    func end() {
        isActive = false
    }
}

/// Characterization tests for the trip lifecycle/navigation seam before the
/// trip start/end/advance/missed-bus glue moves into `TripCoordinator`.
@Suite("Trip lifecycle characterization")
@MainActor
struct TripCharacterizationTests {
    private func makeModel() -> AppModel {
        AppModel(preview: true, reminderCenter: TripCharacterizationReminderCenter())
    }

    private struct RideFixture {
        let routeIndex: Int
        let direction: RouteDirection
        let boardingStopIndex: Int
        let alightingStopIndex: Int
        let trip: TripSchedule?
    }

    private func rideFixture(_ model: AppModel, stopOffset: Int = 0) throws -> RideFixture {
        let store = model.store
        for routeIndex in store.routes.indices {
            guard let direction = store.directions(for: routeIndex)
                .first(where: { $0.stopIndices.count >= stopOffset + 4 }) else { continue }
            let stops = direction.stopIndices
            let boarding = stops[stopOffset]
            let alighting = stops[stopOffset + 3]
            let trip = store.trips(routeIndex: routeIndex, direction: direction.direction).first
            return RideFixture(
                routeIndex: routeIndex,
                direction: direction,
                boardingStopIndex: boarding,
                alightingStopIndex: alighting,
                trip: trip
            )
        }
        throw CharacterFixtureError.noRoute
    }

    private enum CharacterFixtureError: Error {
        case noRoute
    }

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

    @Test("A preview model starts idle with no missed-bus offer")
    func previewTripIsIdle() {
        let model = makeModel()
        #expect(!model.isRiding)
        #expect(!model.tripHasArrived)
        #expect(model.missedBusOffer == nil)
    }

    @Test("Waiting toggles on and off and clears the tired avatar")
    func waitingToggles() {
        let model = makeModel()
        model.toggleWaiting()
        #expect(model.isWaiting)
        model.toggleWaiting()
        #expect(!model.isWaiting)
        #expect(!model.avatarTired)
    }

    @Test("Ending a trip or taking a next departure while idle changes nothing")
    func idleTripActionsAreNoOps() throws {
        let model = makeModel()
        let journeyID = try #require(model.selectedJourney?.id)

        model.endTrip()
        #expect(!model.isRiding)
        #expect(model.tripProgress == nil)
        #expect(model.selectedJourney?.id == journeyID)

        model.useNextDeparture()
        #expect(!model.isRiding)
        #expect(model.selectedJourney?.id == journeyID)
        #expect(model.navigationInstruction == nil)
    }

    @Test("Starting a ride walks, boards at the stop, arrives and ends cleanly")
    func startBoardArriveEnd() throws {
        let model = makeModel()
        let fixture = try rideFixture(model)
        let store = model.store
        let now = Date()
        let departure = now.addingTimeInterval(-60)
        let arrival = now.addingTimeInterval(600)
        let ride = TransitJourneyLeg.ride(
            id: "char-ride-1",
            routeIndex: fixture.routeIndex,
            direction: fixture.direction.direction,
            boardingStopIndex: fixture.boardingStopIndex,
            alightingStopIndex: fixture.alightingStopIndex,
            departure: departure,
            arrival: arrival,
            minutes: 11,
            stopCount: 3,
            routeShortName: store.route(at: fixture.routeIndex)?.shortName ?? "",
            headsign: fixture.direction.headsign,
            mode: store.route(at: fixture.routeIndex)?.mode ?? .bus,
            coordinates: []
        )
        let journey = makeJourney(
            id: "char-one-ride",
            legs: [ride],
            departure: departure,
            arrival: arrival
        )
        model.selectedJourney = journey
        model.selectedRouteIndex = fixture.routeIndex
        model.selectedDirectionID = fixture.direction.id
        model.selectedStopIndex = fixture.boardingStopIndex
        model.trackedDestinationIndex = fixture.alightingStopIndex
        model.focusedLegID = ride.id
        model.vehicles = []
        model.userCoordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)

        model.startTrip()
        #expect(model.isRiding)
        #expect(model.tripProgress?.phase == .walkingToStop)

        let boarding = try #require(store.stopCoordinate(at: fixture.boardingStopIndex))
        model.userCoordinate = boarding
        model.refresh()
        #expect(model.tripProgress?.phase == .onBoard)
        #expect(model.tripProgress?.rideIndex == 0)

        let alighting = try #require(store.stopCoordinate(at: fixture.alightingStopIndex))
        model.userCoordinate = alighting
        model.refresh()
        #expect(model.tripProgress?.phase == .arrived)
        #expect(model.tripHasArrived)

        model.endTrip()
        #expect(!model.isRiding)
        #expect(model.tripProgress == nil)
        #expect(model.tripNavigator == nil)
        #expect(model.navigationInstruction == nil)
    }

    @Test("A two-ride trip advances focus to the second leg after alighting")
    func nextLegAdvancesFocus() throws {
        let model = makeModel()
        let fixture = try rideFixture(model)
        let store = model.store
        let now = Date()
        let firstDeparture = now.addingTimeInterval(-300)
        let firstArrival = now.addingTimeInterval(-30)
        let secondDeparture = now.addingTimeInterval(900)
        let secondArrival = now.addingTimeInterval(1800)
        let stops = fixture.direction.stopIndices
        let first = TransitJourneyLeg.ride(
            id: "char-ride-a",
            routeIndex: fixture.routeIndex,
            direction: fixture.direction.direction,
            boardingStopIndex: stops[0],
            alightingStopIndex: stops[1],
            departure: firstDeparture,
            arrival: firstArrival,
            minutes: 5,
            stopCount: 1,
            routeShortName: store.route(at: fixture.routeIndex)?.shortName ?? "",
            headsign: fixture.direction.headsign,
            mode: store.route(at: fixture.routeIndex)?.mode ?? .bus,
            coordinates: []
        )
        let second = TransitJourneyLeg.ride(
            id: "char-ride-b",
            routeIndex: fixture.routeIndex,
            direction: fixture.direction.direction,
            boardingStopIndex: stops[1],
            alightingStopIndex: stops[3],
            departure: secondDeparture,
            arrival: secondArrival,
            minutes: 15,
            stopCount: 2,
            routeShortName: store.route(at: fixture.routeIndex)?.shortName ?? "",
            headsign: fixture.direction.headsign,
            mode: store.route(at: fixture.routeIndex)?.mode ?? .bus,
            coordinates: []
        )
        let journey = makeJourney(
            id: "char-two-rides",
            legs: [first, second],
            departure: firstDeparture,
            arrival: secondArrival
        )
        model.selectedJourney = journey
        model.selectedRouteIndex = fixture.routeIndex
        model.selectedDirectionID = fixture.direction.id
        model.selectedStopIndex = stops[0]
        model.trackedDestinationIndex = stops[3]
        model.focusedLegID = first.id
        model.vehicles = []
        model.userCoordinate = store.stopCoordinate(at: stops[0])

        model.startTrip()
        #expect(model.tripProgress?.rideIndex == 0)
        #expect(model.tripProgress?.phase == .onBoard)

        model.userCoordinate = store.stopCoordinate(at: stops[1])
        model.refresh()
        #expect(model.tripProgress?.rideIndex == 1)
        #expect(model.tripProgress?.phase == .waitingAtStop)
        #expect(model.focusedLegID == second.id)
        #expect(model.selectedStopIndex == stops[1])

        model.endTrip()
        #expect(!model.isRiding)
        #expect(model.tripProgress == nil)
    }

    @Test("A followed vehicle that already passed the boarding stop offers a missed bus")
    func missedBusOfferAppears() throws {
        let model = makeModel()
        let fixture = try rideFixture(model)
        let trip = try #require(fixture.trip)
        let now = Date()
        let departure = now.addingTimeInterval(600)
        let arrival = departure.addingTimeInterval(600)
        let store = model.store
        let ride = TransitJourneyLeg.ride(
            id: "char-missed-ride",
            routeIndex: fixture.routeIndex,
            direction: fixture.direction.direction,
            boardingStopIndex: fixture.boardingStopIndex,
            alightingStopIndex: fixture.alightingStopIndex,
            departure: departure,
            arrival: arrival,
            minutes: 10,
            stopCount: 3,
            routeShortName: store.route(at: fixture.routeIndex)?.shortName ?? "",
            headsign: fixture.direction.headsign,
            mode: store.route(at: fixture.routeIndex)?.mode ?? .bus,
            coordinates: []
        )
        let journey = makeJourney(
            id: "char-missed",
            legs: [ride],
            departure: departure,
            arrival: arrival
        )
        let boardingPosition = try #require(trip.stops.firstIndex(where: {
            $0.stopIndex == fixture.boardingStopIndex
        }))
        let boarding = try #require(store.stopCoordinate(at: fixture.boardingStopIndex))
        let vehicle = LiveVehicle(
            id: "live-char",
            coordinate: CLLocationCoordinate2D(latitude: boarding.latitude, longitude: boarding.longitude),
            bearing: nil,
            routeIndex: fixture.routeIndex,
            direction: fixture.direction.direction,
            trip: trip,
            label: nil,
            isRealtime: true,
            currentStopSequence: boardingPosition + 2
        )
        model.selectedJourney = journey
        model.selectedRouteIndex = fixture.routeIndex
        model.selectedDirectionID = fixture.direction.id
        model.selectedStopIndex = fixture.boardingStopIndex
        model.trackedDestinationIndex = fixture.alightingStopIndex
        model.focusedLegID = ride.id
        model.vehicles = [vehicle]
        model.userCoordinate = boarding

        model.startTrip()
        model.focusVehicleID = vehicle.id
        model.vehicles = [vehicle]
        model.refresh()

        #expect(model.isRiding)
        #expect(model.missedBusOffer?.rideLegID == ride.id)
        #expect(model.tripProgress?.phase == .waitingAtStop)

        model.useNextDeparture()
        #expect(model.isRiding)
        model.endTrip()
    }

    @Test("An off-route walker schedules one walking reroute to the leg destination")
    func offRouteWalkSchedulesReroute() async throws {
        let store = TransitStore.shared
        let start = CLLocationCoordinate2D(latitude: 40.8300, longitude: 14.2400)
        let middle = CLLocationCoordinate2D(latitude: 40.8300, longitude: 14.2416)
        let end = CLLocationCoordinate2D(latitude: 40.8300, longitude: 14.2430)
        let route = WalkingRoute(
            coordinates: [start, middle, end],
            distanceMeters: 252,
            minutes: 3,
            isApproximate: false,
            steps: []
        )
        let offRoute = CLLocationCoordinate2D(
            latitude: middle.latitude + 0.0009,
            longitude: middle.longitude
        )
        let rerouted = WalkingRoute(
            coordinates: [offRoute, end],
            distanceMeters: 180,
            minutes: 2,
            isApproximate: false,
            steps: []
        )

        let fixture = try rideFixture(AppModel(preview: true))
        let now = Date()
        let walk = TransitJourneyLeg.walk(
            id: "walk-access",
            from: start,
            to: end,
            minutes: 3,
            title: "Walk to stop"
        )
        let ride = TransitJourneyLeg.ride(
            id: "char-offroute-ride",
            routeIndex: fixture.routeIndex,
            direction: fixture.direction.direction,
            boardingStopIndex: fixture.boardingStopIndex,
            alightingStopIndex: fixture.alightingStopIndex,
            departure: now.addingTimeInterval(600),
            arrival: now.addingTimeInterval(1_200),
            minutes: 10,
            stopCount: 3,
            routeShortName: store.route(at: fixture.routeIndex)?.shortName ?? "",
            headsign: fixture.direction.headsign,
            mode: store.route(at: fixture.routeIndex)?.mode ?? .bus,
            coordinates: []
        )
        let journey = makeJourney(
            id: "char-offroute",
            legs: [walk, ride],
            departure: now,
            arrival: now.addingTimeInterval(1_200)
        )
        let walking = try #require(TripNavigator.advance(
            previous: nil,
            journey: journey,
            store: store,
            now: now,
            location: start,
            walkingRoutes: ["walk-access": route]
        ))
        let off = try #require(TripNavigator.advance(
            previous: walking.state,
            journey: journey,
            store: store,
            now: now.addingTimeInterval(45),
            location: offRoute,
            walkingRoutes: ["walk-access": route]
        ))
        #expect(off.state.isOffRoute)
        #expect(off.state.phase == .walkingToStop)
        #expect(TripNavigator.currentWalkingLeg(for: off.state, in: journey)?.id == "walk-access")

        let coordinator = TripCoordinator(
            reminders: TripReminderScheduler(center: TripCharacterizationReminderCenter()),
            liveActivity: TripCharacterizationActivitySink(),
            watchSession: PhoneWatchSession(),
            remindersEnabled: false,
            store: store
        )
        coordinator.isRiding = true
        coordinator.tripNavigator = off.state
        coordinator.currentLocation = { offRoute }
        var routeRequests = 0
        coordinator.walkingRoute = { _, _ in
            routeRequests += 1
            return rerouted
        }

        let coordState = coordinator.tripNavigator
        #expect(coordinator.isRiding)
        #expect(coordState?.isOffRoute == true)
        #expect(coordinator.currentLocation() != nil)
        #expect(coordinator.walkingRoute != nil)

        var appliedJourneyID: String?
        var appliedLegID: String?
        var appliedMinutes: Int?
        coordinator.applyWalkingReroute = { applied, journeyID, legID in
            appliedJourneyID = journeyID
            appliedLegID = legID
            appliedMinutes = applied.minutes
        }
        coordinator.rerouteWalkingIfNeeded(for: journey)
        for _ in 0..<50 where appliedLegID == nil {
            await Task.yield()
        }
        #expect(routeRequests == 1)
        #expect(appliedJourneyID == journey.id)
        #expect(appliedLegID == "walk-access")
        #expect(appliedMinutes == rerouted.minutes)

        // A second off-route tick inside the 15-second throttle does not ask
        // for another route.
        coordinator.rerouteWalkingIfNeeded(for: journey)
        await Task.yield()
        #expect(routeRequests == 1)
    }
}
