import XCTest
import CoreLocation
@testable import HowToGo

/// Final overlays must contain real MapKit walking geometry for access,
/// transfer and egress legs — or no walk segment at all while loading. The
/// planner's straight-line estimates are never drawn.
final class JourneyOverlayTests: XCTestCase {
    private var store: TransitStore!
    private let start = Date(timeIntervalSince1970: 1_797_240_000)

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
    }

    func testUnrefinedJourneyNeverDrawsWalkStraightLines() throws {
        let journey = try twoRideJourney()
        let overlay = JourneyOverlayBuilder.makeOverlay(
            for: journey,
            walkingRoutes: [:],
            store: store
        )

        XCTAssertFalse(overlay.segments.isEmpty)
        let walkSegments = overlay.segments.filter {
            if case .walking = $0.style { return true }
            return false
        }
        XCTAssertTrue(walkSegments.isEmpty, "loading walks must not fall back to a straight line")
    }

    func testRealRoutesCoverAccessTransferAndEgress() throws {
        let journey = try twoRideJourney()
        let routes = [
            "access": realRoute(from: stopCoordinate(0), to: stopCoordinate(1)),
            "transfer": realRoute(from: stopCoordinate(3), to: stopCoordinate(4)),
            "egress": realRoute(from: stopCoordinate(5), to: stopCoordinate(7))
        ]
        let overlay = JourneyOverlayBuilder.makeOverlay(
            for: journey,
            walkingRoutes: routes,
            store: store
        )

        let walkSegments = overlay.segments.filter {
            if case .walking = $0.style { return true }
            return false
        }
        XCTAssertEqual(walkSegments.count, 3)
        XCTAssertEqual(walkSegments.map(\.id), ["0-access", "2-transfer", "4-egress"])
        for segment in walkSegments {
            XCTAssertEqual(segment.style, .walking(approximate: false))
            XCTAssertEqual(segment.coordinates.count, 3, "real MapKit geometry has street points")
        }
    }

    func testShortApproximateConnectorIsDashedButLongOneIsRejected() throws {
        let journey = try twoRideJourney()
        let short = WalkingRoute.approximate(
            from: stopCoordinate(0),
            to: CLLocationCoordinate2D(latitude: stopCoordinate(0).latitude + 0.001, longitude: stopCoordinate(0).longitude)
        )
        let shortOverlay = JourneyOverlayBuilder.makeOverlay(
            for: journey,
            walkingRoutes: ["access": short],
            store: store
        )
        let shortWalks = shortOverlay.segments.filter {
            if case .walking = $0.style { return true }
            return false
        }
        XCTAssertEqual(shortWalks.count, 1)
        XCTAssertEqual(shortWalks.first?.style, .walking(approximate: true))

        let long = WalkingRoute.approximate(
            from: stopCoordinate(0),
            to: CLLocationCoordinate2D(latitude: 40.9300, longitude: 14.4000)
        )
        let longOverlay = JourneyOverlayBuilder.makeOverlay(
            for: journey,
            walkingRoutes: ["access": long],
            store: store
        )
        let longWalks = longOverlay.segments.filter {
            if case .walking = $0.style { return true }
            return false
        }
        XCTAssertTrue(longWalks.isEmpty, "a long straight line must never be drawn")
    }

    func testFocusedLegIsHighlightedAndOtherLegRecedes() throws {
        let journey = try twoRideJourney()
        let overlay = JourneyOverlayBuilder.makeOverlay(
            for: journey,
            walkingRoutes: [:],
            store: store,
            focusedLegID: "ride-2",
            revision: 7
        )

        let rideRoles = overlay.segments.compactMap { segment -> (String, TransitOverlayRole)? in
            if case let .transit(_, role) = segment.style,
               role == .userLeg || role == .otherLeg {
                return (segment.id, role)
            }
            return nil
        }
        XCTAssertEqual(rideRoles.count, 2)
        XCTAssertEqual(rideRoles.first { $0.0.hasSuffix("-ride-2") }?.1, .userLeg)
        XCTAssertEqual(rideRoles.first { $0.0.hasSuffix("-ride-1") }?.1, .otherLeg)
        XCTAssertEqual(overlay.id, "journey-overlay-two-ride-focus-ride-2-r7")
    }

    func testEmptyRouteHasNoWalkSegment() throws {
        let journey = try twoRideJourney()
        let overlay = JourneyOverlayBuilder.makeOverlay(
            for: journey,
            walkingRoutes: ["access": .none()],
            store: store
        )
        let walkSegments = overlay.segments.filter {
            if case .walking = $0.style { return true }
            return false
        }
        XCTAssertTrue(walkSegments.isEmpty)
    }

    // MARK: Helpers

    private func stopCoordinate(_ index: Int) -> CLLocationCoordinate2D {
        store.stops[index].coordinate
    }

    private func realRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) -> WalkingRoute {
        let middle = CLLocationCoordinate2D(
            latitude: (origin.latitude + destination.latitude) / 2,
            longitude: (origin.longitude + destination.longitude) / 2
        )
        return WalkingRoute(
            coordinates: [origin, middle, destination],
            distanceMeters: WalkingRouter.polylineLength([origin, middle, destination]),
            minutes: 3,
            isApproximate: false
        )
    }

    private func twoRideJourney() throws -> TransitJourney {
        let access = TransitJourneyLeg.walk(
            id: "access",
            from: stopCoordinate(0),
            to: stopCoordinate(1),
            minutes: 2,
            title: "Walk to the stop"
        )
        let firstRide = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 2,
            departure: start.addingTimeInterval(5 * 60),
            arrival: start.addingTimeInterval(10 * 60),
            minutes: 5,
            stopCount: 1,
            routeShortName: "R1",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: [stopCoordinate(1), stopCoordinate(2)]
        )
        let transfer = TransitJourneyLeg.walk(
            id: "transfer",
            from: stopCoordinate(3),
            to: stopCoordinate(4),
            minutes: 4,
            title: "Walk to next stop"
        )
        let secondRide = TransitJourneyLeg.ride(
            id: "ride-2",
            routeIndex: 1,
            direction: 0,
            boardingStopIndex: 4,
            alightingStopIndex: 5,
            departure: start.addingTimeInterval(15 * 60),
            arrival: start.addingTimeInterval(20 * 60),
            minutes: 5,
            stopCount: 1,
            routeShortName: "R2",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: [stopCoordinate(4), stopCoordinate(5)]
        )
        let egress = TransitJourneyLeg.walk(
            id: "egress",
            from: stopCoordinate(5),
            to: stopCoordinate(7),
            minutes: 3,
            title: "Walk to destination"
        )
        return TransitJourney(
            id: "overlay-two-ride",
            legs: [access, firstRide, transfer, secondRide, egress],
            departure: start,
            arrival: start.addingTimeInterval(23 * 60),
            totalMinutes: 23,
            walkMinutes: 9,
            waitMinutes: 4,
            transferCount: 1,
            transfers: [("R2", store.stops[4].name)]
        )
    }
}
