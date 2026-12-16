import XCTest
import CoreLocation
@testable import HowToGo

@MainActor
final class RecentSearchesTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeDefaults() throws -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "recent-searches-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func cleanUp(_ suiteName: String) {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    func testRetentionWindowEndsJustAfterSeventyTwoHours() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let base = baseDate
        let recents = RecentSearchesStore(defaults: defaults, now: { base })
        let place = RoutePlace.stop(store.stops[1], index: 1)

        recents.record(place, stopID: store.stops[1].id, at: base)
        XCTAssertEqual(recents.items.count, 1)

        let exactly72h = base.addingTimeInterval(72 * 60 * 60)
        XCTAssertEqual(recents.recent(at: exactly72h).count, 1, "72 hours exactly is still inside the window")

        let justAfter = exactly72h.addingTimeInterval(1)
        XCTAssertTrue(recents.recent(at: justAfter).isEmpty, "one second past 72 hours is expired")
        XCTAssertNil(defaults.data(forKey: RecentSearchesStore.storageKey))

        // Launch path: an entry left on disk is purged when a new store loads.
        recents.record(place, stopID: store.stops[1].id, at: baseDate)
        let relaunched = RecentSearchesStore(defaults: defaults, now: { justAfter })
        XCTAssertTrue(relaunched.items.isEmpty)
        XCTAssertNil(defaults.data(forKey: RecentSearchesStore.storageKey))
    }

    func testDedupeUpdatesDateAndMovesToFront() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let recents = RecentSearchesStore(defaults: defaults, now: { self.baseDate })
        let first = RoutePlace.stop(store.stops[1], index: 1)
        let second = RoutePlace.stop(store.stops[2], index: 2)

        recents.record(first, stopID: store.stops[1].id, at: baseDate)
        let originalID = try XCTUnwrap(recents.items.first?.id)
        recents.record(second, stopID: store.stops[2].id, at: baseDate.addingTimeInterval(60))
        XCTAssertEqual(recents.items.map(\.name), [second.name, first.name])

        let updatedAt = baseDate.addingTimeInterval(120)
        recents.record(first, stopID: store.stops[1].id, at: updatedAt)
        XCTAssertEqual(recents.items.count, 2)
        XCTAssertEqual(recents.items.first?.id, originalID)
        XCTAssertEqual(recents.items.first?.name, first.name)
        XCTAssertEqual(recents.items.first?.searchedAt, updatedAt)
        XCTAssertEqual(recents.items.last?.name, second.name)

        // A non-stop place is deduped by its coordinate as well.
        let coordinate = CLLocationCoordinate2D(latitude: 40.851, longitude: 14.268)
        let mapItem = RoutePlace.mapItem(name: "Piazza Dante", subtitle: nil, coordinate: coordinate, nearestStopIndex: nil)
        recents.record(mapItem, stopID: nil, at: baseDate.addingTimeInterval(180))
        let nearby = RoutePlace.mapItem(
            name: "Piazza Dante",
            subtitle: nil,
            coordinate: CLLocationCoordinate2D(latitude: 40.85103, longitude: 14.26803),
            nearestStopIndex: nil
        )
        recents.record(nearby, stopID: nil, at: baseDate.addingTimeInterval(240))
        XCTAssertEqual(recents.items.filter { $0.name == "Piazza Dante" }.count, 1)
        XCTAssertEqual(recents.items.first?.searchedAt, baseDate.addingTimeInterval(240))
    }

    func testCapsAtThirtyNewestFirst() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let recents = RecentSearchesStore(defaults: defaults, now: { self.baseDate })
        for index in 0..<35 {
            let place = RoutePlace.mapItem(
                name: "Place \(index)",
                subtitle: nil,
                coordinate: CLLocationCoordinate2D(
                    latitude: 40.80 + Double(index) * 0.001,
                    longitude: 14.20 + Double(index) * 0.001
                ),
                nearestStopIndex: nil
            )
            recents.record(place, stopID: nil, at: baseDate.addingTimeInterval(Double(index)))
        }

        XCTAssertEqual(recents.items.count, RecentSearchesStore.maxCount)
        XCTAssertEqual(recents.items.first?.name, "Place 34")
        XCTAssertEqual(recents.items.last?.name, "Place 5")

        let reloaded = RecentSearchesStore(defaults: defaults, now: { self.baseDate })
        XCTAssertEqual(reloaded.items.map(\.name), recents.items.map(\.name))
    }

    func testDeleteAndClearPersist() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let recents = RecentSearchesStore(defaults: defaults, now: { now })
        let first = RoutePlace.stop(store.stops[1], index: 1)
        let second = RoutePlace.stop(store.stops[2], index: 2)
        let third = RoutePlace.stop(store.stops[3], index: 3)
        recents.record(first, stopID: store.stops[1].id, at: now)
        recents.record(second, stopID: store.stops[2].id, at: now)
        recents.record(third, stopID: store.stops[3].id, at: now)

        let secondID = try XCTUnwrap(recents.items.first { $0.name == second.name }?.id)
        recents.delete(id: secondID)
        XCTAssertEqual(Set(recents.items.map(\.name)), Set([first.name, third.name]))

        let reloaded = RecentSearchesStore(defaults: defaults, now: { now })
        XCTAssertEqual(Set(reloaded.items.map(\.name)), Set([first.name, third.name]))

        recents.clear()
        XCTAssertTrue(recents.items.isEmpty)
        let afterClear = RecentSearchesStore(defaults: defaults, now: { now })
        XCTAssertTrue(afterClear.items.isEmpty)
    }

    func testPersistenceAndStopIdentityRoundTrip() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let recents = RecentSearchesStore(defaults: defaults, now: { now })
        let stopPlace = RoutePlace.stop(store.stops[2], index: 2)
        let mapItem = RoutePlace.mapItem(
            name: "Piazza Dante",
            subtitle: "Piazza Dante, Napoli",
            coordinate: CLLocationCoordinate2D(latitude: 40.849, longitude: 14.258),
            nearestStopIndex: nil
        )

        recents.record(stopPlace, stopID: store.stops[2].id, at: now)
        recents.record(mapItem, stopID: nil, at: now.addingTimeInterval(10))

        XCTAssertEqual(RecentSearchesStore.storageKey, "recent_searches_v1")
        XCTAssertEqual(RecentSearchesStore.storageKey, StorageKey.recentSearches)
        XCTAssertNotEqual(RecentSearchesStore.storageKey, SavedPlacesStore.storageKey)

        let reloaded = RecentSearchesStore(defaults: defaults, now: { now })
        XCTAssertEqual(reloaded.items.count, 2)
        let reloadedStop = try XCTUnwrap(reloaded.items.first { $0.name == stopPlace.name })
        let rebuiltStop = reloadedStop.routePlace(in: store)
        XCTAssertTrue(rebuiltStop.isTransitStop)
        XCTAssertEqual(rebuiltStop.stopIndex, 2)

        let reloadedMapItem = try XCTUnwrap(reloaded.items.first { $0.name == "Piazza Dante" })
        let rebuiltMapItem = reloadedMapItem.routePlace(in: store)
        XCTAssertFalse(rebuiltMapItem.isTransitStop)
    }

    func testDeleteMyHistoryAlsoClearsRecentSearches() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let base = baseDate
        let recents = RecentSearchesStore(defaults: defaults, now: { base })
        let model = AppModel(preview: true, recentSearches: recents)
        model.searchModel.recordRecent(RoutePlace.stop(store.stops[1], index: 1))
        XCTAssertEqual(model.searchModel.recentItems.count, 1)

        model.deletePersonalisationHistory()
        XCTAssertTrue(model.searchModel.recentItems.isEmpty)
        XCTAssertTrue(recents.items.isEmpty)
    }

    private func fixtureStore() throws -> TransitStore {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try TransitStore(contentsOf: url)
    }
}
