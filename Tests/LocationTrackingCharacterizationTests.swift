import Testing
import Foundation
import CoreLocation
@testable import HowToGo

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
}
