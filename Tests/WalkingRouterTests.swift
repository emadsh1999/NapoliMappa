import XCTest
import CoreLocation
@testable import HowToGo

/// The walking legs used to be a straight line presented as a real route. These
/// tests pin the plausibility checks and the MapKit-duration replacement.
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
        XCTAssertEqual(route.minutes, max(1, Int((route.distanceMeters / 80).rounded())))
    }

    /// Once MapKit knows the real walk, the itinerary total must use it rather
    /// than the old 80 m/min estimate.
    func testRealWalkDurationReplacesTheEstimateAndRebuildsTheTotal() {
        let walk = TransitJourneyLeg.walk(
            id: "walk-1",
            from: origin,
            to: destination,
            minutes: 3,
            title: "Walk to the stop"
        )
        let journey = TransitJourney(
            id: "journey",
            legs: [walk],
            departure: Date(timeIntervalSince1970: 1_000),
            arrival: Date(timeIntervalSince1970: 1_000 + 3 * 60),
            totalMinutes: 3,
            walkMinutes: 3,
            waitMinutes: 0,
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
        XCTAssertEqual(updated.totalMinutes, 7)
        XCTAssertEqual(updated.legs.first?.minutes, 7)
        XCTAssertEqual(updated.legs.first?.coordinates.count, 2)

        // A dashed fallback must not pretend to be a measured walk.
        let approximate = WalkingRoute(
            coordinates: [origin, destination],
            distanceMeters: 240,
            minutes: 3,
            isApproximate: true
        )
        XCTAssertEqual(journey.updatingWalking(using: ["walk-1": approximate]).walkMinutes, 3)
    }
}
