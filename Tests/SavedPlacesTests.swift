import XCTest
import CoreLocation
@testable import HowToGo

final class SavedPlacesTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "saved-places-tests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    func testAppGroupAndStorageKeyAreTheDocumentedOnes() {
        XCTAssertEqual(SavedPlacesStore.appGroupID, "group.com.emad.howtogo")
        XCTAssertEqual(SavedPlacesStore.storageKey, "saved_places_v1")
    }

    func testAddRenameReorderDeleteAndPersistence() throws {
        let store = try fixtureStore()
        let savedStore = SavedPlacesStore(defaults: defaults)

        let first = savedStore.add(
            RoutePlace.stop(store.stops[1], index: 1),
            stopID: store.stops[1].id
        )
        let duplicate = savedStore.add(
            RoutePlace.stop(store.stops[1], index: 1),
            stopID: store.stops[1].id
        )
        XCTAssertEqual(first.id, duplicate.id, "the same stop should not be saved twice")
        XCTAssertEqual(savedStore.places.count, 1)

        let second = savedStore.add(
            RoutePlace.stop(store.stops[2], index: 2),
            stopID: store.stops[2].id
        )
        let home = savedStore.add(
            SavedPlace(
                name: "Home",
                subtitle: "Saved address",
                latitude: 40.845,
                longitude: 14.255
            )
        )
        XCTAssertEqual(savedStore.places.map(\.id), [first.id, second.id, home.id])

        savedStore.rename(id: first.id, to: "  Work  ")
        XCTAssertEqual(savedStore.places.first?.name, "Work")

        savedStore.move(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(savedStore.places.map(\.id), [home.id, first.id, second.id])

        let reloaded = SavedPlacesStore(defaults: defaults)
        XCTAssertEqual(reloaded.places.map(\.id), [home.id, first.id, second.id])
        XCTAssertEqual(reloaded.places.first?.name, "Home")

        savedStore.delete(id: second.id)
        XCTAssertEqual(savedStore.places.map(\.id), [home.id, first.id])

        let afterDelete = SavedPlacesStore(defaults: defaults)
        XCTAssertEqual(afterDelete.places.map(\.id), [home.id, first.id])
    }

    func testSavedStopResolvesItsCurrentIndexAndKeepsName() throws {
        let store = try fixtureStore()
        let saved = SavedPlace(
            place: RoutePlace.stop(store.stops[3], index: 3),
            stopID: store.stops[3].id
        )

        let place = saved.routePlace(in: store)
        XCTAssertEqual(place.stopIndex, 3)
        XCTAssertTrue(place.isTransitStop)
        XCTAssertEqual(place.name, store.stops[3].name)
        XCTAssertEqual(place.id, "saved-\(saved.id)")
        XCTAssertEqual(place.coordinate.latitude, store.stops[3].latitude, accuracy: 0.000_001)
    }

    func testStaleStopIDFallsBackToTheSavedCoordinate() throws {
        let store = try fixtureStore()
        let saved = SavedPlace(
            name: "Old stop",
            latitude: 40.851,
            longitude: 14.261,
            stopID: "REMOVED:123"
        )

        let place = saved.routePlace(in: store)
        XCTAssertNil(place.stopIndex)
        XCTAssertFalse(place.isTransitStop)
        XCTAssertEqual(place.coordinate.latitude, 40.851, accuracy: 0.000_001)
        XCTAssertEqual(place.coordinate.longitude, 14.261, accuracy: 0.000_001)
    }

    func testSaveWithNameSkipAndEmptyFallback() throws {
        let store = try fixtureStore()
        let savedStore = SavedPlacesStore(defaults: defaults)
        let stop = RoutePlace.stop(store.stops[1], index: 1)

        let named = savedStore.add(stop, stopID: store.stops[1].id, enteredName: "  Home  ")
        XCTAssertEqual(named.name, "Home")

        let address = RoutePlace.mapItem(
            name: "",
            subtitle: "Via Toledo 12",
            coordinate: CLLocationCoordinate2D(latitude: 40.846, longitude: 14.249),
            nearestStopIndex: nil
        )
        let skipped = savedStore.add(address, stopID: nil, enteredName: nil)
        XCTAssertEqual(skipped.name, "Via Toledo 12")

        let blank = RoutePlace.mapItem(
            name: "Piazza Dante",
            subtitle: nil,
            coordinate: CLLocationCoordinate2D(latitude: 40.848, longitude: 14.250),
            nearestStopIndex: nil
        )
        let empty = savedStore.add(blank, stopID: nil, enteredName: "   ")
        XCTAssertEqual(empty.name, "Piazza Dante")

        let longName = String(repeating: "N", count: 50)
        savedStore.rename(id: named.id, to: longName)
        XCTAssertEqual(savedStore.places.first?.name.count, SavedPlaceName.maximumLength)

        let reloaded = SavedPlacesStore(defaults: defaults)
        XCTAssertEqual(reloaded.places.map(\.name), ["NNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNNN", "Via Toledo 12", "Piazza Dante"])
    }

    func testExistingSavedPlacesDecodeWithoutACustomNameField() throws {
        let original = SavedPlace(
            id: "legacy-1",
            name: "Stazione",
            subtitle: "Piazza Garibaldi",
            latitude: 40.852,
            longitude: 14.272,
            stopID: "STOP:1"
        )
        let data = try JSONEncoder().encode([original])
        defaults.set(data, forKey: SavedPlacesStore.storageKey)
        let loaded = SavedPlacesStore(defaults: defaults)
        XCTAssertEqual(loaded.places, [original])
    }

    @MainActor
    func testDeleteWaitsForConfirmation() throws {
        let store = try fixtureStore()
        let controller = SavedPlacesController(store: SavedPlacesStore(defaults: defaults))
        controller.placePendingName = RoutePlace.stop(store.stops[1], index: 1)
        let first = try XCTUnwrap(controller.commitName(entered: "Work", stopID: store.stops[1].id))
        controller.placePendingName = RoutePlace.stop(store.stops[2], index: 2)
        let second = try XCTUnwrap(controller.commitName(entered: "Uni", stopID: store.stops[2].id))

        XCTAssertFalse(controller.confirmPendingRemoval())
        XCTAssertEqual(controller.places.count, 2)

        controller.requestRemoval(ids: [first.id])
        XCTAssertEqual(controller.pendingRemoval?.title, "Remove Work from saved places?")
        XCTAssertEqual(controller.places.count, 2)

        controller.cancelPendingRemoval()
        XCTAssertNil(controller.pendingRemoval)
        XCTAssertEqual(controller.places.count, 2)

        controller.requestRemoval(ids: [first.id, second.id, "missing"])
        XCTAssertEqual(controller.pendingRemoval?.title, "Remove 2 places?")
        XCTAssertTrue(controller.confirmPendingRemoval())
        XCTAssertTrue(controller.places.isEmpty)
    }

    @MainActor
    func testSkipNamingKeepsTheDefaultName() throws {
        let store = try fixtureStore()
        let controller = SavedPlacesController(store: SavedPlacesStore(defaults: defaults))
        controller.placePendingName = RoutePlace.stop(store.stops[2], index: 2)
        controller.skipNaming(stopID: store.stops[2].id)
        XCTAssertEqual(controller.places.count, 1)
        XCTAssertEqual(controller.places.first?.name, store.stops[2].name)
        XCTAssertNil(controller.placePendingName)
    }

    func testDeepLinkRoundTrip() throws {
        let id = UUID().uuidString
        let url = try XCTUnwrap(SavedPlaceLink.url(for: id))
        XCTAssertEqual(url.scheme, "howtogo")
        XCTAssertEqual(SavedPlaceLink.savedPlaceID(from: url), id)

        let pathStyle = try XCTUnwrap(URL(string: "howtogo:///route?saved=\(id)"))
        XCTAssertEqual(SavedPlaceLink.savedPlaceID(from: pathStyle), id)

        XCTAssertNil(SavedPlaceLink.savedPlaceID(from: URL(string: "https://route?saved=\(id)")!))
        XCTAssertNil(SavedPlaceLink.savedPlaceID(from: URL(string: "howtogo://other?saved=\(id)")!))
        XCTAssertNil(SavedPlaceLink.savedPlaceID(from: URL(string: "howtogo://route")!))
        XCTAssertNil(SavedPlaceLink.savedPlaceID(from: URL(string: "howtogo://route?saved=")!))
    }

    private func fixtureStore() throws -> TransitStore {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try TransitStore(contentsOf: url)
    }
}
