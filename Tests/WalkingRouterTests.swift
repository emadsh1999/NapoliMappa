import XCTest
import CoreLocation
@testable import HowToGo

/// Walking legs are real MapKit routes whenever MapKit answers. These tests
/// pin the plausibility checks, the stubbable MapKit boundary, the single
/// retry, caching, the explicit straight dotted fallback (never dropped after
/// a failure) and the duration/step replacement on the itinerary.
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

    func testApproximateConnectorIsMarkedAndTwoPoints() {
        let route = WalkingRoute.approximate(from: origin, to: destination)
        XCTAssertTrue(route.isApproximate)
        XCTAssertEqual(route.coordinates.count, 2)
        XCTAssertTrue(route.isDrawable)
        XCTAssertTrue(route.steps.isEmpty)
        XCTAssertEqual(route.minutes, max(1, Int((route.distanceMeters / 80).rounded())))
    }

    func testLongApproximateConnectorIsStillDrawableSoTheWalkLegIsNeverDropped() {
        let far = CLLocationCoordinate2D(latitude: 40.8600, longitude: 14.3000)
        let route = WalkingRoute.approximate(from: origin, to: far)
        XCTAssertTrue(route.isApproximate)
        XCTAssertTrue(route.isDrawable, "a failed long walk must stay as a labelled dotted fallback")
        XCTAssertEqual(route.coordinates.count, 2)
        XCTAssertTrue(route.steps.isEmpty)
    }

    func testDashPatternsAreAlwaysDashedAndDifferForRealAndApproximate() {
        let real = OverlayStyle.walkingDashPattern(approximate: false)
        let approximate = OverlayStyle.walkingDashPattern(approximate: true)
        XCTAssertFalse(real.isEmpty, "a walking line must never render solid like a road")
        XCTAssertFalse(approximate.isEmpty)
        XCTAssertNotEqual(real, approximate)
        XCTAssertLessThan(
            approximate.map(\.intValue).first ?? 0,
            real.map(\.intValue).first ?? 0,
            "the approximate fallback uses a finer dotted pattern"
        )
        XCTAssertGreaterThanOrEqual(approximate.map(\.intValue).last ?? 0, 4)
    }

    // MARK: Stubbed MapKit router

    func testRealMapKitRouteIsUsedAfterOneRetryAndCached() async {
        let path = [
            origin,
            CLLocationCoordinate2D(latitude: 40.8404, longitude: 14.2510),
            destination
        ]
        let length = WalkingRouter.polylineLength(path)
        let steps = [
            WalkingStep(instruction: "Turn right", distanceMeters: 80),
            WalkingStep(instruction: "Turn left toward the stop", distanceMeters: 90)
        ]
        let response = MapKitWalkingResult(
            coordinates: path,
            distanceMeters: length,
            expectedTravelTime: length / 1.3,
            steps: steps
        )
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .success(response)
        ])
        let router = WalkingRouter(
            provider: provider,
            retryDelays: [0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertFalse(route.isApproximate)
        XCTAssertEqual(route.coordinates.count, 3)
        XCTAssertTrue(route.isDrawable)
        XCTAssertEqual(route.steps, steps)
        XCTAssertEqual(route.minutes, max(1, Int((length / 1.3 / 60).rounded())))
        let callsAfterSuccess = await provider.callCount()
        XCTAssertEqual(callsAfterSuccess, 2, "one transient failure should be retried once")

        let cached = await router.route(from: origin, to: destination)
        XCTAssertEqual(cached.coordinates.count, 3)
        let callsAfterCache = await provider.callCount()
        XCTAssertEqual(callsAfterCache, 2, "a real route should be served from the pair cache")
    }

    func testFailedMapKitLookupRetriesOnceThenReturnsTheApproximateFallback() async {
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .failure(StubWalkingError())
        ])
        let router = WalkingRouter(
            provider: provider,
            retryDelays: [0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertTrue(route.isApproximate)
        XCTAssertTrue(route.isDrawable)
        XCTAssertEqual(route.coordinates.count, 2)
        XCTAssertTrue(route.steps.isEmpty)
        let calls = await provider.callCount()
        XCTAssertEqual(calls, 2, "MapKit is retried exactly once before the fallback")
        let fallbacks = await router.approximateFallbackCount()
        XCTAssertEqual(fallbacks, 1)

        // Approximate fallbacks are not cached: a later preview retries MapKit.
        _ = await router.route(from: origin, to: destination)
        let callsAfterRetry = await provider.callCount()
        XCTAssertEqual(callsAfterRetry, 4)
    }

    func testDefaultRouterRetriesExactlyOnce() async {
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .failure(StubWalkingError())
        ])
        let router = WalkingRouter(provider: provider)

        let route = await router.route(from: origin, to: destination)
        XCTAssertTrue(route.isApproximate)
        XCTAssertTrue(route.isDrawable)
        let calls = await provider.callCount()
        XCTAssertEqual(calls, 2, "the default configuration retries once")
    }

    func testFailedLongMapKitLookupStillReturnsADrawableApproximateFallback() async {
        let start = origin
        let far = CLLocationCoordinate2D(latitude: 40.8600, longitude: 14.3000)
        let provider = StubWalkingProvider(responses: [
            .failure(StubWalkingError()),
            .failure(StubWalkingError())
        ])
        let router = WalkingRouter(
            provider: provider,
            retryDelays: [0]
        )

        let route = await router.route(from: start, to: far)
        XCTAssertTrue(route.isApproximate, "a failed long walk is still a visible fallback")
        XCTAssertTrue(route.isDrawable)
        XCTAssertEqual(route.coordinates.count, 2)
        XCTAssertEqual(route.coordinates.first?.latitude ?? 0, start.latitude, accuracy: 0.000_001)
        XCTAssertEqual(route.coordinates.last?.latitude ?? 0, far.latitude, accuracy: 0.000_001)
        XCTAssertEqual(route.coordinates.last?.longitude ?? 0, far.longitude, accuracy: 0.000_001)
        XCTAssertTrue(route.steps.isEmpty)
        let expectedMinutes = max(1, Int((route.distanceMeters / 80).rounded()))
        XCTAssertEqual(route.minutes, expectedMinutes)
        let calls = await provider.callCount()
        XCTAssertEqual(calls, 2)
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
            .success(bogus)
        ])
        let router = WalkingRouter(
            provider: provider,
            retryDelays: [0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertTrue(route.isApproximate)
        XCTAssertTrue(route.isDrawable)
        let calls = await provider.callCount()
        XCTAssertEqual(calls, 2)
    }

    /// Once MapKit knows the real walk, the itinerary total, the leg itself and
    /// the Live Activity's walking phase all use the same duration and steps.
    func testRealWalkDurationReplacesTheEstimateAndRebuildsTheTotal() throws {
        let walk = TransitJourneyLeg.walk(
            id: "walk-1",
            from: origin,
            to: destination,
            minutes: 3,
            title: "Walk to the stop",
            targetName: "Corso A"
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
        let steps = [
            WalkingStep(instruction: "Turn right", distanceMeters: 80),
            WalkingStep(instruction: "Turn left toward the stop", distanceMeters: 90)
        ]
        let route = WalkingRoute(
            coordinates: [
                origin,
                CLLocationCoordinate2D(latitude: 40.8404, longitude: 14.2510),
                destination
            ],
            distanceMeters: 240,
            minutes: 7,
            isApproximate: false,
            steps: steps
        )
        let updated = journey.updatingWalking(using: ["walk-1": route])
        XCTAssertEqual(updated.walkMinutes, 7)
        XCTAssertEqual(updated.totalMinutes, 24)
        XCTAssertEqual(updated.arrival, journey.arrival.addingTimeInterval(4 * 60))
        let updatedLeg = try XCTUnwrap(updated.legs.first)
        XCTAssertEqual(updatedLeg.minutes, 7)
        XCTAssertEqual(updatedLeg.walkDistanceMeters, 240)
        XCTAssertEqual(updatedLeg.isApproximateWalk, false)
        XCTAssertEqual(updatedLeg.coordinates.count, 3, "the resolved street geometry replaces the two-point estimate")
        XCTAssertEqual(updatedLeg.walkSteps, steps)
        XCTAssertEqual(updatedLeg.walkTargetName, "Corso A")
        XCTAssertEqual(TransitItinerary.walkHeadlineText(for: updatedLeg), "Walk 7 min to Corso A")

        // The same refined journey prices the walk shown by the Live Activity.
        XCTAssertEqual(TripActivityBuilder.walkMinutesBefore(ride, in: updated), 7)
        let base = Date(timeIntervalSince1970: 1_000)
        XCTAssertGreaterThanOrEqual(
            TripActivityBuilder.staleDate(for: updated, now: base),
            updated.arrival
        )

        // A dotted fallback is applied too (never silently dropped) and is
        // flagged approximate with no invented turn-by-turn steps.
        let approximate = WalkingRoute(
            coordinates: [origin, destination],
            distanceMeters: 720,
            minutes: 9,
            isApproximate: true,
            steps: steps
        )
        let fallback = journey.updatingWalking(using: ["walk-1": approximate])
        XCTAssertEqual(fallback.walkMinutes, 9)
        XCTAssertEqual(fallback.totalMinutes, 26)
        let fallbackLeg = try XCTUnwrap(fallback.legs.first)
        XCTAssertTrue(fallbackLeg.isApproximateWalk)
        XCTAssertEqual(fallbackLeg.walkDistanceMeters, 720)
        XCTAssertEqual(fallbackLeg.coordinates.count, 2)
        XCTAssertTrue(fallbackLeg.walkSteps.isEmpty)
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
            retryDelays: [0]
        )

        let route = await router.route(from: origin, to: destination)
        XCTAssertFalse(route.isApproximate)
        XCTAssertEqual(route.steps, steps)
        XCTAssertEqual(route.steps.map(\.symbol), ["arrow.turn.up.right", "arrow.turn.up.left"])

        // A dotted fallback never carries turn-by-turn steps.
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
