import XCTest
import CoreLocation
import MapKit
@testable import HowToGo

@MainActor
final class UserLocationMarkerTests: XCTestCase {
    private let dante = CLLocationCoordinate2D(latitude: 40.8437, longitude: 14.2527)
    private let toledo = CLLocationCoordinate2D(latitude: 40.8430, longitude: 14.2490)

    // MARK: Retention and searching

    func testRetainedPositionIsUsedOnlyWhileTheFixIsBrieflyMissing() {
        XCTAssertEqual(
            UserLocationPresentation.displayedCoordinate(fix: dante, lastKnown: toledo)?.latitude,
            dante.latitude
        )
        XCTAssertEqual(
            UserLocationPresentation.displayedCoordinate(fix: nil, lastKnown: toledo)?.latitude,
            toledo.latitude
        )
        XCTAssertNil(UserLocationPresentation.displayedCoordinate(fix: nil, lastKnown: nil))

        XCTAssertFalse(UserLocationPresentation.isSearching(fix: dante, lastKnown: toledo))
        XCTAssertTrue(UserLocationPresentation.isSearching(fix: nil, lastKnown: toledo))
        XCTAssertFalse(
            UserLocationPresentation.isSearching(fix: nil, lastKnown: nil),
            "with no position at all there is nothing to retain"
        )
    }

    func testAppModelRetainsLastKnownPositionAndRecenterToken() throws {
        let model = AppModel(preview: true)
        let original = try XCTUnwrap(model.displayedUserCoordinate)
        XCTAssertFalse(model.isSearchingForUserLocation)
        XCTAssertEqual(model.retainedUserCoordinate?.latitude ?? 0, original.latitude, accuracy: 0.000_001)

        // Simulate the fix briefly becoming unavailable.
        model.userCoordinate = nil
        XCTAssertEqual(model.displayedUserCoordinate?.latitude ?? 0, original.latitude, accuracy: 0.000_001)
        XCTAssertEqual(model.displayedUserCoordinate?.longitude ?? 0, original.longitude, accuracy: 0.000_001)
        XCTAssertTrue(model.isSearchingForUserLocation)

        let token = model.recenterToken
        model.recenterOnUser()
        XCTAssertEqual(model.recenterToken, token + 1, "Recenter still works on the retained position")

        model.userCoordinate = toledo
        XCTAssertEqual(model.displayedUserCoordinate?.latitude ?? 0, toledo.latitude, accuracy: 0.000_001)
        XCTAssertFalse(model.isSearchingForUserLocation)
        XCTAssertEqual(model.retainedUserCoordinate?.latitude ?? 0, toledo.latitude, accuracy: 0.000_001)
    }

    // MARK: Accuracy circle and heading cone

    func testAccuracyRadiusIsShownOnlyForUsefulFixes() {
        XCTAssertEqual(UserLocationPresentation.accuracyRadius(5), 5)
        XCTAssertEqual(UserLocationPresentation.accuracyRadius(35), 35)
        XCTAssertEqual(UserLocationPresentation.accuracyRadius(250), 250)
        XCTAssertNil(UserLocationPresentation.accuracyRadius(nil))
        XCTAssertNil(UserLocationPresentation.accuracyRadius(0))
        XCTAssertNil(UserLocationPresentation.accuracyRadius(-1))
        XCTAssertNil(UserLocationPresentation.accuracyRadius(300), "wide cell fixes are not a useful circle")
        XCTAssertNil(UserLocationPresentation.accuracyRadius(.nan))
        XCTAssertNil(UserLocationPresentation.accuracyRadius(.infinity))
    }

    func testHeadingConeUsesOnlyValidCourses() {
        XCTAssertEqual(UserLocationPresentation.heading(from: 0), 0)
        XCTAssertEqual(UserLocationPresentation.heading(from: 180), 180)
        XCTAssertEqual(UserLocationPresentation.heading(from: 359.5), 359.5)
        XCTAssertNil(UserLocationPresentation.heading(from: nil))
        XCTAssertNil(UserLocationPresentation.heading(from: -1))
        XCTAssertNil(UserLocationPresentation.heading(from: 360))
        XCTAssertNil(UserLocationPresentation.heading(from: .nan))
    }

    // MARK: Followed vehicle and camera follow policy

    func testOnlyTheFollowedVehicleGetsTheDistinctMarker() {
        XCTAssertEqual(
            UserLocationPresentation.followedVehicleID(focusVehicleID: "v1", isRiding: true),
            "v1"
        )
        XCTAssertNil(UserLocationPresentation.followedVehicleID(focusVehicleID: "v1", isRiding: false))
        XCTAssertNil(UserLocationPresentation.followedVehicleID(focusVehicleID: nil, isRiding: true))
        XCTAssertNil(UserLocationPresentation.followedVehicleID(focusVehicleID: "", isRiding: true))
    }

    func testCameraFollowsUserDuringTripAndRecenterRestoresAfterPan() {
        // Starting a trip turns follow on.
        XCTAssertTrue(MapFollowPolicy.followsUserDuringTrip(
            isRiding: true,
            wasRiding: false,
            recenterRequested: false,
            followsUser: false,
            userIsInteracting: false
        ))
        // A pan during the trip turns it off so the map does not fight the user.
        XCTAssertFalse(MapFollowPolicy.followsUserDuringTrip(
            isRiding: true,
            wasRiding: true,
            recenterRequested: false,
            followsUser: true,
            userIsInteracting: true
        ))
        // It stays off on later ticks until Recenter.
        XCTAssertFalse(MapFollowPolicy.followsUserDuringTrip(
            isRiding: true,
            wasRiding: true,
            recenterRequested: false,
            followsUser: false,
            userIsInteracting: false
        ))
        // Recenter turns it back on.
        XCTAssertTrue(MapFollowPolicy.followsUserDuringTrip(
            isRiding: true,
            wasRiding: true,
            recenterRequested: true,
            followsUser: false,
            userIsInteracting: false
        ))
        // After the trip ends follow is always off.
        XCTAssertFalse(MapFollowPolicy.followsUserDuringTrip(
            isRiding: false,
            wasRiding: true,
            recenterRequested: true,
            followsUser: true,
            userIsInteracting: false
        ))
    }

    // MARK: Wiring guards

    func testPersonMarkerIsNeverHiddenWhileRidingAndSupportsHeadingAndSearching() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let mapSource = try String(
            contentsOf: root.appendingPathComponent("Sources/Map/TransitMapView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(mapSource.contains("isHidden = model.isRiding"))
        XCTAssertFalse(mapSource.contains("view.isHidden = personRiding"))
        XCTAssertFalse(mapSource.contains("personView?.isHidden = model.isRiding"))
        XCTAssertTrue(mapSource.contains("personView?.isHidden = false"))
        XCTAssertTrue(mapSource.contains("view.isHidden = false"))
        XCTAssertTrue(mapSource.contains("displayedUserCoordinate"))
        XCTAssertTrue(mapSource.contains("mapView.insertOverlay(circle"))
        XCTAssertTrue(mapSource.contains("MKCircle"))
        XCTAssertTrue(mapSource.contains("func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay)"))
        XCTAssertTrue(mapSource.contains("MKCircleRenderer"))
        XCTAssertTrue(mapSource.contains("MapFollowPolicy.followsUserDuringTrip"))
        XCTAssertTrue(mapSource.contains("isUserInteractingWithMap"))
        XCTAssertTrue(mapSource.contains("view.zPriority = .defaultSelected"), "labels stay above the person marker")
        XCTAssertTrue(mapSource.contains("view.zPriority = .defaultUnselected"), "person uses lower z than labels")
        XCTAssertTrue(mapSource.contains("marker=\\(markerStatus)"))
        XCTAssertTrue(mapSource.contains("follow=\\(followsUserDuringTrip ? \"user\" : \"off\")"))

        let person = try String(
            contentsOf: root.appendingPathComponent("Sources/Map/PersonAnnotationView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(person.contains("coneLayer"))
        XCTAssertTrue(person.contains("func setHeading"))
        XCTAssertTrue(person.contains("func setSearching"))
        XCTAssertTrue(person.contains("map-user-marker"))
        XCTAssertTrue(person.contains("isHidden = false") || person.contains("isHidden = !searching"))
        XCTAssertFalse(person.contains("setRiding(_ riding: Bool) {\n        isHidden"))

        let vehicle = try String(
            contentsOf: root.appendingPathComponent("Sources/Map/VehicleAnnotationView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(vehicle.contains("followBadge"))
        XCTAssertTrue(vehicle.contains("isFollowed"))
        XCTAssertTrue(vehicle.contains("Followed vehicle %@"))
    }

    func testRecenterButtonAndSearchingBannerAreWired() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let screen = try String(
            contentsOf: root.appendingPathComponent("Sources/App/MapScreen.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(screen.contains("map-recenter-user"))
        XCTAssertTrue(screen.contains("Recenter on my location"))
        XCTAssertTrue(screen.contains("banner-searching-location"))
        XCTAssertTrue(screen.contains("Searching for location…"))
        XCTAssertTrue(screen.contains("model.displayedUserCoordinate != nil"))
    }

    func testNewMarkerCopyIsLocalizedInItalian() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Localizable.xcstrings"))
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        for key in [
            "Recenter on my location",
            "Searching for location…",
            "Your location",
            "Your location, searching for location",
            "Your location, following trip",
            "Your location, following trip, searching for location",
            "Vehicle %@",
            "Followed vehicle %@",
        ] {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], "missing \(key)")
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
            let italian = try XCTUnwrap(localizations["it"] as? [String: Any])
            let unit = try XCTUnwrap(italian["stringUnit"] as? [String: Any])
            XCTAssertEqual(unit["state"] as? String, "translated", key)
            XCTAssertFalse((unit["value"] as? String ?? "").isEmpty, key)
        }
    }

    // MARK: Location plausibility hardening

    func testLocationValidationRejectsBogusCoordinates() {
        XCTAssertTrue(LocationValidation.isUsableCoordinate(dante))
        XCTAssertFalse(LocationValidation.isUsableCoordinate(CLLocationCoordinate2D(latitude: 0, longitude: 0)))
        XCTAssertFalse(LocationValidation.isUsableCoordinate(
            CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
        ), "a fix in London must never drag the Naples map away")
        XCTAssertFalse(LocationValidation.isUsableCoordinate(
            CLLocationCoordinate2D(latitude: .nan, longitude: 14.25)
        ))
        XCTAssertFalse(LocationValidation.isUsableCoordinate(
            CLLocationCoordinate2D(latitude: 40.84, longitude: .infinity)
        ))
        XCTAssertFalse(LocationValidation.isUsableCoordinate(CLLocationCoordinate2D(latitude: 91, longitude: 14.25)))
        XCTAssertFalse(LocationValidation.isUsableCoordinate(CLLocationCoordinate2D(latitude: 40.84, longitude: 181)))
    }

    func testLocationPolicyRejectsStaleInaccurateNullIslandAndFarFixes() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func fix(
            _ coordinate: CLLocationCoordinate2D = CLLocationCoordinate2D(latitude: 40.8437, longitude: 14.2527),
            accuracy: CLLocationAccuracy = 20,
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

        XCTAssertTrue(LocationPolicy.accepts(fix(timestamp: now), now: now))
        XCTAssertTrue(LocationPolicy.accepts(fix(timestamp: now.addingTimeInterval(-30)), now: now))
        XCTAssertFalse(LocationPolicy.accepts(fix(timestamp: now.addingTimeInterval(-600)), now: now), "stale cached fix")
        XCTAssertFalse(LocationPolicy.accepts(fix(timestamp: now.addingTimeInterval(600)), now: now), "future timestamp")
        XCTAssertFalse(LocationPolicy.accepts(fix(accuracy: -1, timestamp: now), now: now))
        XCTAssertTrue(LocationPolicy.accepts(fix(accuracy: 500, timestamp: now), now: now))
        XCTAssertFalse(LocationPolicy.accepts(fix(accuracy: 501, timestamp: now), now: now))
        XCTAssertFalse(LocationPolicy.accepts(fix(accuracy: .nan, timestamp: now), now: now))
        XCTAssertFalse(LocationPolicy.accepts(
            fix(CLLocationCoordinate2D(latitude: 0, longitude: 0), timestamp: now),
            now: now
        ), "Null Island is never a real fix")
        XCTAssertTrue(LocationPolicy.accepts(
            fix(CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278), timestamp: now),
            now: now
        ), "out-of-area fixes are accepted into state")
    }

    func testDisplayedCoordinateAndSearchingIgnoreInvalidValues() {
        let bogus = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let nan = CLLocationCoordinate2D(latitude: .nan, longitude: 14.25)

        let fallback = UserLocationPresentation.displayedCoordinate(fix: bogus, lastKnown: dante)
        XCTAssertEqual(fallback?.latitude ?? 0, dante.latitude, accuracy: 0.000_001)
        let fallbackNaN = UserLocationPresentation.displayedCoordinate(fix: nan, lastKnown: toledo)
        XCTAssertEqual(fallbackNaN?.latitude ?? 0, toledo.latitude, accuracy: 0.000_001)
        XCTAssertNil(UserLocationPresentation.displayedCoordinate(fix: bogus, lastKnown: bogus))
        XCTAssertNil(UserLocationPresentation.displayedCoordinate(fix: nil, lastKnown: nan))

        XCTAssertTrue(UserLocationPresentation.isSearching(fix: bogus, lastKnown: dante))
        XCTAssertFalse(UserLocationPresentation.isSearching(fix: dante, lastKnown: toledo))
        XCTAssertFalse(UserLocationPresentation.isSearching(fix: bogus, lastKnown: bogus))
    }

    func testAppModelIgnoresInvalidDirectCoordinateAssignments() throws {
        let model = AppModel(preview: true)
        let original = try XCTUnwrap(model.displayedUserCoordinate)

        model.userCoordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        XCTAssertNil(model.userCoordinate)
        XCTAssertEqual(model.displayedUserCoordinate?.latitude ?? 0, original.latitude, accuracy: 0.000_001)
        XCTAssertTrue(model.isSearchingForUserLocation)

        model.userCoordinate = CLLocationCoordinate2D(latitude: .nan, longitude: 14.25)
        XCTAssertNil(model.userCoordinate)

        model.userCoordinate = toledo
        XCTAssertEqual(model.userCoordinate?.latitude ?? 0, toledo.latitude, accuracy: 0.000_001)
        XCTAssertFalse(model.isSearchingForUserLocation)
    }

    func testMapCameraGuardsInvalidCoordinates() {
        XCTAssertTrue(MapCameraHelper.isValidCoordinate(dante))
        XCTAssertFalse(MapCameraHelper.isValidCoordinate(CLLocationCoordinate2D(latitude: .nan, longitude: 14.25)))
        XCTAssertFalse(MapCameraHelper.isValidCoordinate(CLLocationCoordinate2D(latitude: 40.84, longitude: .infinity)))
        XCTAssertFalse(MapCameraHelper.isValidCoordinate(CLLocationCoordinate2D(latitude: 91, longitude: 14.25)))

        let camera = MKMapCamera(lookingAtCenter: dante, fromDistance: 1_800, pitch: 0, heading: 0)
        let unchanged = MapCameraHelper.camera(
            from: camera,
            centeredAt: CLLocationCoordinate2D(latitude: .nan, longitude: 14.25)
        )
        XCTAssertEqual(unchanged.centerCoordinate.latitude, dante.latitude, accuracy: 0.000_001)
        XCTAssertEqual(unchanged.centerCoordinate.longitude, dante.longitude, accuracy: 0.000_001)
    }

    func testSharedLocationStoreRejectsBogusFixes() throws {
        let suite = "LocationValidationTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let valid = CLLocation(
            coordinate: dante,
            altitude: 0,
            horizontalAccuracy: 20,
            verticalAccuracy: 5,
            timestamp: now
        )
        XCTAssertTrue(SharedLocationStore.record(valid, defaults: defaults))
        XCTAssertEqual(SharedLocationStore.lastKnown(from: defaults)?.latitude ?? 0, dante.latitude, accuracy: 0.000_001)

        let bogus = CLLocation(latitude: 0, longitude: 0)
        XCTAssertFalse(SharedLocationStore.record(bogus, defaults: defaults))
        XCTAssertEqual(SharedLocationStore.lastKnown(from: defaults)?.latitude ?? 0, dante.latitude, accuracy: 0.000_001)

        let farAway = SharedLocation(latitude: 51.5074, longitude: -0.1278, updatedAt: now)
        defaults.set(try JSONEncoder().encode(farAway), forKey: SharedLocationStore.storageKey)
        XCTAssertNil(SharedLocationStore.lastKnown(from: defaults))
    }
}
