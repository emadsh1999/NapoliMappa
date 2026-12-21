import Testing
import Foundation
import CoreLocation
@testable import HowToGo

private final class CharacterizationLocationProvider: LocationProviding {
    var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    var onUpdate: ((CLLocation) -> Void)?
    var onAuthorization: ((CLAuthorizationStatus) -> Void)?
    var onFailure: ((Error) -> Void)?
    func start() {}
    func refreshIdleLocation() {}
    func setForegroundTracking(_ active: Bool, requestIdleFix: Bool) {}
    func beginTripTracking() {}
    func endTripTracking() {}
}

/// Characterization tests for the location tracking seam before its provider
/// lifecycle moves into `LocationTrackingCoordinator`. The observable model
/// fields and public entry points must keep behaving exactly as before.
@Suite("Location tracking characterization")
@MainActor
struct LocationTrackingCharacterizationTests {
    @Test("Preview model exposes the demo fix as the displayed location")
    func previewFix() throws {
        let model = AppModel(preview: true)
        #expect(model.locationState == .demo)
        #expect(model.hasLocationFix)
        let coordinate = try #require(model.displayedUserCoordinate)
        #expect(model.retainedUserCoordinate?.latitude == coordinate.latitude)
        #expect(model.retainedUserCoordinate?.longitude == coordinate.longitude)
        #expect(model.userHorizontalAccuracy == 35)

        let token = model.recenterToken
        model.recenterOnUser()
        #expect(model.recenterToken == token + 1)
    }

    @Test("Recentering without any displayed position does nothing")
    func recenterWithoutPosition() {
        let model = AppModel(preview: true)
        model.userCoordinate = nil
        // The retained preview position keeps recenter enabled.
        let token = model.recenterToken
        model.recenterOnUser()
        #expect(model.recenterToken == token + 1)
        #expect(model.displayedUserCoordinate != nil)
    }

    @Test("Scene changes keep the demo fix and only act when the active flag flips")
    func scenePhaseToggles() throws {
        let realtime = RealtimeCoordinator(interval: 3_600) {
            ANMRealtimeSnapshot(vehicles: [], stopUpdates: [:], fetchedAt: Date())
        }
        let model = AppModel(preview: true, realtime: realtime)
        let before = try #require(model.displayedUserCoordinate)

        model.setSceneActive(false)
        #expect(model.locationState == .demo)
        #expect(model.hasLocationFix)
        model.setSceneActive(true)

        let after = try #require(model.displayedUserCoordinate)
        #expect(abs(after.latitude - before.latitude) < 0.000_001)
        #expect(abs(after.longitude - before.longitude) < 0.000_001)
        #expect(model.locationState == .demo)
    }

    @Test("The coordinator ignores implausible fixes before they reach the map or widget")
    func rejectsInvalidFixes() async throws {
        let provider = CharacterizationLocationProvider()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let coordinator = LocationTrackingCoordinator(
            provider: provider,
            now: { now },
            recordSharedLocation: { _ in true }
        )
        var accepted: [CLLocation] = []
        var publishes = 0
        coordinator.onLocationAccepted = { accepted.append($0) }
        coordinator.onPublishWidget = { publishes += 1 }

        func fix(
            _ coordinate: CLLocationCoordinate2D = CLLocationCoordinate2D(latitude: 40.8437, longitude: 14.2527),
            accuracy: CLLocationAccuracy = 15,
            timestamp: Date
        ) -> CLLocation {
            CLLocation(
                coordinate: coordinate,
                altitude: 0,
                horizontalAccuracy: accuracy,
                verticalAccuracy: 5,
                timestamp: timestamp
            )
        }

        provider.onUpdate?(fix(timestamp: now))
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(coordinator.locationState == .live)
        #expect(coordinator.userCoordinate?.latitude == 40.8437)
        #expect(accepted.count == 1)
        #expect(publishes == 1)

        let invalid = [
            fix(CLLocationCoordinate2D(latitude: 0, longitude: 0), timestamp: now),
            fix(CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278), timestamp: now),
            fix(accuracy: 500, timestamp: now),
            fix(timestamp: now.addingTimeInterval(-600))
        ]
        for location in invalid {
            provider.onUpdate?(location)
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(coordinator.userCoordinate?.latitude == 40.8437)
        #expect(coordinator.locationState == .live)
        #expect(accepted.count == 1, "invalid fixes must not trigger location callbacks")
        #expect(publishes == 1, "invalid fixes must not publish the widget")

        coordinator.setUserCoordinate(CLLocationCoordinate2D(latitude: 0, longitude: 0))
        #expect(coordinator.userCoordinate == nil, "bogus direct assignments clear the live fix")
        #expect(coordinator.retainedUserCoordinate?.latitude == 40.8437, "the map keeps the last real position")
    }
}
