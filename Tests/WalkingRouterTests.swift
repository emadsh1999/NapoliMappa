import XCTest
import CoreLocation
@testable import HowToGo

/// The walking legs used to be a straight line presented as a real route. These
/// tests pin the plausibility checks, the stubbable MapKit boundary, retries,
/// caching, short-only fallbacks and the MapKit-duration replacement.
final class WalkingRouterTests: XCTestCase {
    private let origin = CLLocationCoordinate2D(latitude: 40.8400, longitude: 14.2500)
    private let destination = CLLocationCoordinate2D(latitude: 40.8410, longitude: 14.2520)

    func testARealStreetRouteIsAccepted() {
        let path = [
            origin,
            CLLocationCoordinate2D(latitude: 40.8404, longitude: 14.2510),
            destination
        ]
        XCTAssertTrue(WalkingRouter.isPlausible(
            coordinates: path,
            from: origin,
            to: destination,
            reportedDistance: WalkingRouter.polylineLength(path),
            expectedTravelTime: WalkingRouter.polylineLength(path) / 1.3
        ))
    }

    func testARouteThreeTimesLongerThanTheStraightLineIsRejected() {
        let path = [
            origin,
            CLLocationCoordinate2D(latitude: 40.8400, longitude: 14.2650),
            CLLocationCoordinate2D(latitude: 40.8410, longitude: 14.2400),
            destination
        ]
        XCTAssertFalse(WalkingRouter.isPlausible(
            coordinates: path,
            from: origin,
            to: destination,
            reportedDistance: WalkingRouter.polylineLength(path),
            expectedTravelTime: WalkingRouter.polylineLength(path) / 1.3
        ))
    }

    func testARouteThatDoesNotReachTheDestinationIsRejected() {
        let path = [
            origin,
            CLLocationCoordinate2D(latitude: 40.8404, longitude: 14.2510)
        ]
        XCTAssertFalse(WalkingRouter.isPlausible(
            coordinates: path,
            from: origin,
            to: destination,
            reportedDistance: 200,
            expectedTravelTime: 150
        ))
    }

    func testAnImpossibleDurationIsRejected() {
        let path = [origin, destination]
        XCTAssertFalse(WalkingRouter.isPlausible(
            coordinates: path,
            from: origin,
            to: destination,
            reportedDistance: 200,
            expectedTravelTime: 0
        ))
        XCTAssertFalse(WalkingRouter.isPlausible(
            coordinates: path,
            from: origin,
            to: destination,
            reportedDistance: 200,
            expectedTravelTime: 30 * 60
        ))
    }

    func testApproximateConnectorIsMarkedAndShort() {
        let route = WalkingRoute.approximate(from: origin, to: destination)
        XCTAssertTrue(route.isApproximate)
        XCTAssertEqual(route.coordinates.count, 2)
        XCTAssertTrue(route.isDrawable)
        XCTAssertEqual(route.minutes, max(1, Int((route.distanceMeters / 80).rounded())))
    }

    func testLongApproximateConnectorIsNeverDrawable() {
        let far = CLLocationCoordinate2D(latitude: 40.8600, longitude: 14.3000)
        let route = WalkingRoute.approximate(from: origin, to: far)
        XCTAssertTrue(route.isApproximate)
        XCTAssertFalse(route.isDrawable, "a long straight line must never reach the map")
    }

    // MARK: Stubbed MapKit router

    func testRealMapKitRouteIsUsedAfterTransientRetriesAndCached() async {
        let path = [
            origin,
            CLLocationCoordinate2D(latitude: 40.8404, longitude: 14.2510),
            destination
        ]
        let length = WalkingRouter.polylineLength(path)
        let response = MapKitWalkingResult(
            coordinates: path,
            distanceMeters: length,
            expectedTravelTime: length / 1.3
        )
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .failure(StubWalkingError()),
            .success(response)
        ])
        let router = WalkingRouter(
            provider: provider,
            waterChecker: StubWaterChecker(crosses: false),
            retryDelays: [0, 0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertFalse(route.isApproximate)
        XCTAssertEqual(route.coordinates.count, 3)
        XCTAssertTrue(route.isDrawable)
        XCTAssertEqual(route.minutes, max(1, Int((length / 1.3 / 60).rounded())))
        let callsAfterSuccess = await provider.callCount()
        XCTAssertEqual(callsAfterSuccess, 3, "two transient failures should be retried")

        let cached = await router.route(from: origin, to: destination)
        XCTAssertEqual(cached.coordinates.count, 3)
        let callsAfterCache = await provider.callCount()
        XCTAssertEqual(callsAfterCache, 3, "a real route should be served from the pair cache")
    }

    func testFailedMapKitLookupFallsBackOnlyToAShortDashedConnector() async {
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .failure(StubWalkingError()),
            .failure(StubWalkingError())
        ])
        let router = WalkingRouter(
            provider: provider,
            waterChecker: StubWaterChecker(crosses: false),
            retryDelays: [0, 0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertTrue(route.isApproximate)
        XCTAssertTrue(route.isDrawable)
        XCTAssertEqual(route.coordinates.count, 2)
        let calls = await provider.callCount()
        XCTAssertEqual(calls, 3)
        let fallbacks = await router.approximateFallbackCount()
        XCTAssertEqual(fallbacks, 1)

        // Approximate fallbacks are not cached: a later preview retries MapKit.
        _ = await router.route(from: origin, to: destination)
        let callsAfterRetry = await provider.callCount()
        XCTAssertEqual(callsAfterRetry, 6)
    }

    func testFailedLongMapKitLookupReturnsNoLine() async {
        let start = origin
        let far = CLLocationCoordinate2D(latitude: 40.8600, longitude: 14.3000)
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .failure(StubWalkingError()),
            .failure(StubWalkingError())
        ])
        let router = WalkingRouter(
            provider: provider,
            waterChecker: StubWaterChecker(crosses: false),
            retryDelays: [0, 0]
        )

        let route = await router.route(from: start, to: far)
        XCTAssertTrue(route.coordinates.isEmpty, "a failed long walk must not become a straight line")
        XCTAssertFalse(route.isDrawable)
        let calls = await provider.callCount()
        XCTAssertEqual(calls, 3)
    }

    func testFailedFallbackOverWaterReturnsNoLine() async {
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .failure(StubWalkingError()),
            .failure(StubWalkingError())
        ])
        let router = WalkingRouter(
            provider: provider,
            waterChecker: StubWaterChecker(crosses: true),
            retryDelays: [0, 0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertTrue(route.coordinates.isEmpty)
        XCTAssertFalse(route.isDrawable)
    }

    func testImplausibleMapKitResultIsRejectedAndFallsBack() async {
        // A route that ends far from the requested destination.
        let bogus = MapKitWalkingResult(
            coordinates: [origin, CLLocationCoordinate2D(latitude: 40.8450, longitude: 14.2600)],
            distanceMeters: 200,
            expectedTravelTime: 150
        )
        let provider = StubWalkingProvider(responses: [
            .success(bogus),
            .success(bogus),
            .success(bogus)
        ])
        let router = WalkingRouter(
            provider: provider,
            waterChecker: StubWaterChecker(crosses: false),
            retryDelays: [0, 0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertTrue(route.isApproximate)
        let calls = await provider.callCount()
        XCTAssertEqual(calls, 3)
    }

    /// Once MapKit knows the real walk, the itinerary total, the leg itself and
    /// the Live Activity's walking phase all use the same duration.
    func testRealWalkDurationReplacesTheEstimateAndRebuildsTheTotal() {
        let walk = TransitJourneyLeg.walk(
            id: "walk-1",
            from: origin,
            to: destination,
            minutes: 3,
            title: "Walk to the stop"
        )
        let ride = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 0,
            alightingStopIndex: 1,
            departure: Date(timeIntervalSince1970: 1_000 + 10 * 60),
            arrival: Date(timeIntervalSince1970: 1_000 + 20 * 60),
            minutes: 10,
            stopCount: 1,
            routeShortName: "R1",
            headsign: "Dest",
            mode: .bus,
            coordinates: []
        )
        let journey = TransitJourney(
            id: "journey",
            legs: [walk, ride],
            departure: Date(timeIntervalSince1970: 1_000),
            arrival: Date(timeIntervalSince1970: 1_000 + 20 * 60),
            totalMinutes: 20,
            walkMinutes: 3,
            waitMinutes: 7,
            transferCount: 0,
            transfers: []
        )
        let route = WalkingRoute(
            coordinates: [origin, destination],
            distanceMeters: 240,
            minutes: 7,
            isApproximate: false
        )
        let updated = journey.updatingWalking(using: ["walk-1": route])
        XCTAssertEqual(updated.walkMinutes, 7)
        XCTAssertEqual(updated.totalMinutes, 24)
        XCTAssertEqual(updated.arrival, journey.arrival.addingTimeInterval(4 * 60))
        XCTAssertEqual(updated.legs.first?.minutes, 7)
        XCTAssertEqual(updated.legs.first?.walkDistanceMeters, 240)
        XCTAssertEqual(updated.legs.first?.isApproximateWalk, false)
        XCTAssertEqual(updated.legs.first?.coordinates.count, 2)

        // The same refined journey prices the walk shown by the Live Activity.
        XCTAssertEqual(TripActivityBuilder.walkMinutesBefore(ride, in: updated), 7)
        let base = Date(timeIntervalSince1970: 1_000)
        XCTAssertGreaterThanOrEqual(
            TripActivityBuilder.staleDate(for: updated, now: base),
            updated.arrival
        )

        // A dashed fallback must not pretend to be a measured walk.
        let approximate = WalkingRoute(
            coordinates: [origin, destination],
            distanceMeters: 240,
            minutes: 3,
            isApproximate: true
        )
        XCTAssertEqual(journey.updatingWalking(using: ["walk-1": approximate]).walkMinutes, 3)
    }

    func testMapKitStepsArePreservedOnRealRoutesAndNeverOnApproximateOnes() async {
        let path = [
            origin,
            CLLocationCoordinate2D(latitude: 40.8404, longitude: 14.2510),
            destination
        ]
        let steps = [
            WalkingStep(instruction: "Turn right", distanceMeters: 80),
            WalkingStep(instruction: "Turn left toward the stop", distanceMeters: 90)
        ]
        let result = MapKitWalkingResult(
            coordinates: path,
            distanceMeters: WalkingRouter.polylineLength(path),
            expectedTravelTime: 120,
            steps: steps
        )
        let provider = StubWalkingProvider(responses: [.success(result)])
        let router = WalkingRouter(
            provider: provider,
            waterChecker: StubWaterChecker(crosses: false),
            retryDelays: [0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertFalse(route.isApproximate)
        XCTAssertEqual(route.steps, steps)
        XCTAssertEqual(route.steps.map(\.symbol), ["arrow.turn.up.right", "arrow.turn.up.left"])

        // A dashed fallback never carries turn-by-turn steps.
        let fallback = WalkingRoute(
            coordinates: path,
            distanceMeters: 100,
            minutes: 1,
            isApproximate: true,
            steps: steps
        )
        XCTAssertTrue(fallback.steps.isEmpty)
        XCTAssertEqual(WalkingStep.symbol(for: "At the roundabout, take the first exit"), "arrow.triangle.turn.up.right.circle")
        XCTAssertEqual(WalkingStep.symbol(for: "Svolta a destra"), "arrow.turn.up.right")
    }
}

private struct StubWalkingError: Error {}

private actor StubWalkingProvider: WalkingDirectionsProviding {
    private var responses: [Result<MapKitWalkingResult?, Error>]
    private var calls = 0

    init(responses: [Result<MapKitWalkingResult?, Error>]) {
        self.responses = responses
    }

    func walkingRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async throws -> MapKitWalkingResult? {
        calls += 1
        guard !responses.isEmpty else { return nil }
        return try responses.removeFirst().get()
    }

    func callCount() -> Int { calls }
}

private struct StubWaterChecker: WalkingWaterChecking {
    let crosses: Bool

    func crossesWater(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> Bool {
        crosses
    }
}
