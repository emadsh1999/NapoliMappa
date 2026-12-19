import Testing
import Foundation
import CoreLocation
import MapKit
import ActivityKit
@testable import HowToGo

@Suite("Heat, refresh and overlay policy")
struct HeatPolicyTests {
    @Test("Idle and background maps have no refresh timer; active route is slow, followed trip is fast")
    func refreshCadence() {
        #expect(RefreshLoopPolicy.cadence(
            isRiding: false,
            tripArrived: false,
            isWaiting: false,
            hasRouteActivity: false,
            isSceneActive: true
        ) == .idle)
        #expect(RefreshCadence.idle.interval == nil)

        let slow = RefreshLoopPolicy.cadence(
            isRiding: false,
            tripArrived: false,
            isWaiting: false,
            hasRouteActivity: true,
            isSceneActive: true
        )
        #expect(slow == .slow)
        #expect(slow.interval == 15)

        let fast = RefreshLoopPolicy.cadence(
            isRiding: true,
            tripArrived: false,
            isWaiting: false,
            hasRouteActivity: true,
            isSceneActive: true
        )
        #expect(fast == .fast)
        #expect(fast.interval == 1)

        #expect(RefreshLoopPolicy.cadence(
            isRiding: false,
            tripArrived: false,
            isWaiting: false,
            hasRouteActivity: true,
            isSceneActive: false
        ) == .idle, "backgrounded idle app must not poll")

        #expect(RefreshLoopPolicy.cadence(
            isRiding: true,
            tripArrived: true,
            isWaiting: false,
            hasRouteActivity: true,
            isSceneActive: true
        ) == .idle, "an arrived trip stops its fast clock")

        #expect(RefreshLoopPolicy.cadence(
            isRiding: false,
            tripArrived: false,
            isWaiting: true,
            hasRouteActivity: false,
            isSceneActive: true
        ) == .fast)
    }

    @Test("Location policy uses coarse one-shot idle fixes, foreground route updates and precise tracking only for a followed trip")
    func locationPolicy() {
        #expect(LocationPolicy.idleAccuracy == kCLLocationAccuracyNearestTenMeters)
        #expect(LocationPolicy.foregroundAccuracy == kCLLocationAccuracyNearestTenMeters)
        #expect(LocationPolicy.trackingAccuracy == kCLLocationAccuracyBest)
        #expect(LocationPolicy.idleDistanceFilter == 25)
        #expect(LocationPolicy.foregroundDistanceFilter >= 10)
        #expect(LocationPolicy.foregroundDistanceFilter <= 15)
        #expect(LocationPolicy.trackingDistanceFilter == 15)
        #expect((15...25).contains(LocationPolicy.idleDistanceFilter))
        #expect((15...25).contains(LocationPolicy.trackingDistanceFilter))
        #expect(LocationPolicy.activityType == .otherNavigation)
        #expect(LocationPolicy.maxFixAge <= 90)
        // Foreground route/directions tracking never keeps background GPS on.
        #expect(LocationPolicy.foregroundAllowsBackgroundUpdates == false)
        #expect(LocationPolicy.idleAllowsBackgroundUpdates == false)
        #expect(LocationPolicy.trackingAllowsBackgroundUpdates == true)
        // iOS may pause a stationary vehicle during a trip unless disabled.
        #expect(LocationPolicy.idlePausesAutomatically == true)
        #expect(LocationPolicy.trackingPausesAutomatically == false)
        #expect(LocationPolicy.foregroundPausesAutomatically == false)
    }

    @Test("Trip mode turns automatic pause off in Core Location and endTripTracking turns it back on")
    @MainActor
    func trackingPauseSwitches() {
        // Core Location applies these switches from LocationMode.
        #expect(LocationMode.trip.pausesAutomatically == false)
        #expect(LocationMode.trip.allowsBackgroundUpdates == true)
        #expect(LocationMode.idle.pausesAutomatically == true)
        #expect(LocationMode.idle.allowsBackgroundUpdates == false)
        #expect(LocationMode.foreground.pausesAutomatically == false)
        #expect(LocationMode.foreground.allowsBackgroundUpdates == false)

        let provider = LocationProvider()
        // Provider init applies idle policy.
        #expect(provider.appliedMode == .idle)

        // configureTripTracking() applies this exact mode: a vehicle waiting
        // at a stop must not make iOS stop delivering location updates.
        provider.apply(.trip)
        #expect(provider.appliedMode == .trip)
        #expect(provider.appliedMode.pausesAutomatically == false)
        #expect(provider.appliedMode.allowsBackgroundUpdates == true)

        // endTripTracking() returns to idle even without authorization.
        provider.endTripTracking()
        #expect(provider.appliedMode == .idle)
        #expect(provider.appliedMode.pausesAutomatically == true)
        #expect(provider.appliedMode.allowsBackgroundUpdates == false)

        // Foreground route tracking is continuous but never background GPS.
        provider.apply(.foreground)
        #expect(provider.appliedMode == .foreground)
        #expect(provider.appliedMode.pausesAutomatically == false)
        #expect(provider.appliedMode.allowsBackgroundUpdates == false)
    }

    @Test("Refresh cadence stays warm for an open place/route context, idle after background")
    func routeContextCadence() {
        #expect(RefreshLoopPolicy.cadence(
            isRiding: false,
            tripArrived: false,
            isWaiting: false,
            hasRouteActivity: true,
            isSceneActive: true
        ) == .slow)
        #expect(RefreshLoopPolicy.cadence(
            isRiding: false,
            tripArrived: false,
            isWaiting: false,
            hasRouteActivity: true,
            isSceneActive: false
        ) == .idle)
    }

    @Test("Base rail shapes are simplified, de-duplicated across directions and skip buses")
    func baseRailSimplification() {
        var dense: [CLLocationCoordinate2D] = []
        for step in 0...200 {
            dense.append(CLLocationCoordinate2D(
                latitude: 40.84 + Double(step) * 0.00001,
                longitude: 14.25 + Double(step) * 0.00001
            ))
        }
        let simplified = BaseRailLineBuilder.simplified(dense, minimumDistance: 25)
        #expect(simplified.count < dense.count / 3)
        #expect(simplified.first?.latitude == dense.first?.latitude)
        #expect(simplified.last?.latitude == dense.last?.latitude)

        let a = CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25)
        let b = CLLocationCoordinate2D(latitude: 40.85, longitude: 14.26)
        let c = CLLocationCoordinate2D(latitude: 40.86, longitude: 14.27)
        let routes = [
            TransitRoute(id: "L1", shortName: "L1", longName: "Metro", mode: .metro, colorHex: "F8E414"),
            TransitRoute(id: "B1", shortName: "B1", longName: "Bus", mode: .bus, colorHex: nil)
        ]
        let metroDirections = [
            RouteDirection(id: "0-0", routeIndex: 0, direction: 0, headsign: "A", stopIndices: [0, 1], shape: [a, b, c]),
            RouteDirection(id: "0-1", routeIndex: 0, direction: 1, headsign: "B", stopIndices: [1, 0], shape: [c, b, a])
        ]
        let busDirections = [
            RouteDirection(id: "1-0", routeIndex: 1, direction: 0, headsign: "Bus", stopIndices: [0, 1], shape: [a, b, c])
        ]
        let shapes = BaseRailLineBuilder.shapes(
            routes: routes,
            directions: [metroDirections, busDirections],
            minimumDistance: 1
        )
        #expect(shapes.count == 1, "reverse directions and bus shapes must not double the overlay")
        #expect(shapes.first?.routeIndex == 0)
        #expect(shapes.first?.coordinates.count == 3)
    }

    @Test("Follow camera copy keeps the chosen 3D pitch, zoom and heading")
    func followPreservesCamera() {
        let oldCenter = CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25)
        let newCenter = CLLocationCoordinate2D(latitude: 40.85, longitude: 14.26)
        let current = MKMapCamera(lookingAtCenter: oldCenter, fromDistance: 1_800, pitch: 60, heading: 35)
        let followed = MapCameraHelper.camera(from: current, centeredAt: newCenter)
        #expect(followed.centerCoordinate.latitude == newCenter.latitude)
        #expect(followed.centerCoordinate.longitude == newCenter.longitude)
        #expect(followed.centerCoordinateDistance == 1_800)
        #expect(followed.pitch == 60)
        #expect(followed.heading == 35)
    }

    @Test("Live Activity updates ignore timestamp-only changes and detect real state changes")
    func liveActivityMeaningfulChange() {
        let base = TripActivityAttributes.ContentState(
            phase: .walkingToStop,
            routeShortName: "R1",
            headsign: "Dest",
            lineColorHex: nil,
            boardingStopName: "A",
            alightingStopName: "B",
            departure: Date(timeIntervalSince1970: 1000),
            arrival: Date(timeIntervalSince1970: 1600),
            updatedAt: Date(timeIntervalSince1970: 100),
            minutesToDeparture: 5,
            stopsAway: nil,
            stopsRemaining: nil,
            isRealtime: true,
            message: "Walk",
            legIndex: 0,
            legCount: 2
        )
        var tick = base
        tick.updatedAt = Date(timeIntervalSince1970: 115)
        tick.minutesToDeparture = 4
        tick.progress = 0.4
        tick.countdown = Date(timeIntervalSince1970: 1300)
        tick.stopsAway = 2
        #expect(!TripActivityChange.isMeaningful(from: base, to: tick))

        var moved = base
        moved.nextStep = "Board at the stop"
        #expect(TripActivityChange.isMeaningful(from: base, to: moved))

        var nextLeg = base
        nextLeg.phase = .waitingAtStop
        #expect(TripActivityChange.isMeaningful(from: base, to: nextLeg))
    }

    @Test("MapKit directions cache reuses a plan and shares one calculation")
    func mapKitCache() async throws {
        let cache = MapKitRouteCache(
            now: { Date(timeIntervalSince1970: 10_000) },
            lifetime: 600
        )
        let origin = CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25)
        let destination = CLLocationCoordinate2D(latitude: 40.85, longitude: 14.26)
        let key = MapKitRouteCache.Key(from: origin, to: destination, mode: .walking)
        let counter = CallCounter()
        let plan: @Sendable () async throws -> RoutePlan = {
            _ = await counter.increment()
            return RoutePlan(
                id: "walk-1",
                mode: .walking,
                distanceMeters: 1200,
                durationMinutes: 15,
                coordinates: [origin, destination],
                steps: [],
                isEstimate: false
            )
        }

        let first = try await cache.plan(for: key, compute: plan)
        let second = try await cache.plan(for: key, compute: plan)
        let count = await counter.value
        #expect(first.id == second.id)
        #expect(count == 1, "second call must hit the cache instead of MKDirections")
    }
}

private actor CallCounter {
    private(set) var value = 0

    @discardableResult
    func increment() -> Int {
        value += 1
        return value
    }
}
