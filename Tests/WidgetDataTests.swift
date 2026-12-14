import XCTest
import CoreLocation
@testable import HowToGo

final class WidgetDataTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "widget-data-tests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    func testSavedPlacesAreReadableFromTheSharedStorage() {
        let places = [
            SavedPlace(name: "Home", latitude: 40.845, longitude: 14.255),
            SavedPlace(name: "Work", latitude: 40.851, longitude: 14.261)
        ]
        SavedPlaceStorage.save(places, to: defaults)
        XCTAssertEqual(SavedPlaceStorage.load(from: defaults).map(\.name), ["Home", "Work"])
        XCTAssertEqual(SavedPlaceStorage.appGroupID, "group.com.emad.howtogo")
    }

    func testLastKnownLocationUpdatesAndDetectsSignificantMoves() throws {
        let first = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 40.845, longitude: 14.255),
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertTrue(SharedLocationStore.record(first, defaults: defaults))
        let stored = try XCTUnwrap(SharedLocationStore.lastKnown(from: defaults))
        XCTAssertEqual(stored.latitude, 40.845, accuracy: 0.000_001)
        XCTAssertEqual(stored.longitude, 14.255, accuracy: 0.000_001)

        let tinyMove = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 40.845_1, longitude: 14.255_1),
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertFalse(SharedLocationStore.record(tinyMove, defaults: defaults))

        let realMove = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 40.851, longitude: 14.261),
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertTrue(SharedLocationStore.record(realMove, defaults: defaults))
        XCTAssertEqual(
            SharedLocationStore.lastKnown(from: defaults)?.latitude ?? 0,
            40.851,
            accuracy: 0.000_001
        )
    }

    func testNearestSavedPlaceUsesTheLastKnownLocation() {
        let home = SavedPlace(name: "Home", latitude: 40.845, longitude: 14.255)
        let work = SavedPlace(name: "Work", latitude: 40.860, longitude: 14.270)

        let nearHome = SavedPlaceSelection.nearest(
            to: CLLocationCoordinate2D(latitude: 40.845_2, longitude: 14.255_2),
            in: [work, home]
        )
        XCTAssertEqual(nearHome?.name, "Home")

        let nearWork = SavedPlaceSelection.nearest(
            to: CLLocationCoordinate2D(latitude: 40.860_1, longitude: 14.270_1),
            in: [home, work]
        )
        XCTAssertEqual(nearWork?.name, "Work")

        XCTAssertNil(SavedPlaceSelection.nearest(to: nil, in: [home, work]))
    }

    func testTimelineRefreshStaysInsideTheRequestedWindow() {
        XCTAssertGreaterThanOrEqual(SharedLocationStore.timelineMinutes, 15)
        XCTAssertLessThanOrEqual(SharedLocationStore.timelineMinutes, 30)
    }
}
