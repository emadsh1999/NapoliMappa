import Testing
import Foundation
import CoreLocation
@testable import HowToGo

@MainActor
@Suite("Search, saved-place and map-control view models")
struct ViewModelTests {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeDefaults() throws -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "view-model-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func cleanUp(_ suiteName: String) {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    private func fixtureStore() throws -> TransitStore {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try TransitStore(contentsOf: url)
    }

    // MARK: SearchViewModel

    @Test("Search view model owns query lifecycle and suggestions")
    func searchQueryLifecycle() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let recents = RecentSearchesStore(defaults: defaults, now: { self.baseDate })
        let search = SearchViewModel(store: store, recents: recents, initialQuery: "Piazza")

        #expect(search.trimmedQuery == "Piazza")
        search.updateSuggestions(near: nil)
        #expect(search.suggestions.contains { $0.title == "Piazza A" })

        #expect(search.beginResolving())
        #expect(!search.beginResolving(), "a second tap cannot start a competing resolution")
        search.finishResolving(failed: true)
        #expect(!search.isResolving)
        #expect(search.resolveFailed)

        search.resetQuery(near: nil)
        #expect(search.query.isEmpty)
        #expect(search.suggestions.isEmpty)
        #expect(!search.isResolving)
        #expect(!search.resolveFailed)

        search.open()
        #expect(search.isShowingSearch)
        search.close()
        #expect(!search.isShowingSearch)
    }

    @Test("Search view model records resume-safe recents with stop ids")
    func searchRecents() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let recents = RecentSearchesStore(defaults: defaults, now: { self.baseDate })
        let search = SearchViewModel(store: store, recents: recents)
        let stopPlace = RoutePlace.stop(store.stops[1], index: 1)

        search.recordRecent(stopPlace, at: baseDate)
        #expect(search.recentItems.count == 1)
        #expect(search.recentItems.first?.stopID == store.stops[1].id)

        let updated = baseDate.addingTimeInterval(120)
        search.recordRecent(stopPlace, at: updated)
        #expect(search.recentItems.count == 1)
        #expect(search.recentItems.first?.searchedAt == updated)

        let mapTimestamp = updated
        search.recordRecent(
            .mapItem(
                name: "Piazza A",
                subtitle: "Piazza A, Napoli",
                coordinate: CLLocationCoordinate2D(latitude: 40.844, longitude: 14.254),
                nearestStopIndex: nil
            ),
            at: mapTimestamp
        )
        #expect(search.recentItems.count == 2)
        #expect(search.recentItems.first?.stopID == nil)

        search.purgeExpiredRecents(at: mapTimestamp.addingTimeInterval(72 * 60 * 60))
        #expect(search.recentItems.count == 2, "exactly 72 hours is still kept")
        search.purgeExpiredRecents(at: mapTimestamp.addingTimeInterval(72 * 60 * 60 + 1))
        #expect(search.recentItems.isEmpty, "one second past 72 hours is expired")

        search.recordRecent(stopPlace, at: updated)
        search.deleteRecent(id: search.recentItems[0].id)
        #expect(search.recentItems.isEmpty)
        search.recordRecent(stopPlace, at: updated)
        search.clearRecents()
        #expect(search.recentItems.isEmpty)
    }

    // MARK: MapControlsModel

    @Test("Map controls persist 2D/3D and layer style across launches")
    func mapControlsPersistence() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }

        let controls = MapControlsModel(defaults: defaults)
        #expect(!controls.is3D)
        #expect(controls.style == .standard)
        #expect(controls.modeTitle == "3D", "flat map button offers the mode it will switch to")
        #expect(controls.modeToggleAccessibilityLabel == String(localized: "Switch to 3D map"))

        controls.toggle3D()
        #expect(controls.is3D)
        controls.style = .hybrid
        #expect(defaults.bool(forKey: StorageKey.mapIs3D))
        #expect(defaults.string(forKey: StorageKey.mapStyle) == MapLayerOption.hybrid.rawValue)

        let relaunched = MapControlsModel(defaults: defaults)
        #expect(relaunched.is3D)
        #expect(relaunched.style == .hybrid)
        #expect(relaunched.modeTitle == "2D", "3D map button offers the mode it will switch to")
        #expect(relaunched.modeToggleAccessibilityLabel == String(localized: "Switch to 2D map"))

        relaunched.set3D(false)
        #expect(!defaults.bool(forKey: StorageKey.mapIs3D))
        #expect(MapControlsModel(defaults: defaults).style == .hybrid)

        defaults.set("unknown-style", forKey: StorageKey.mapStyle)
        #expect(MapControlsModel(defaults: defaults).style == .standard)
    }

    // MARK: SavedPlacesViewModel

    @Test("Saved-place view model covers skip, naming and confirmed removal")
    func savedPlacesFlow() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let savedStore = SavedPlacesStore(defaults: defaults)
        let model = SavedPlacesViewModel(
            store: store,
            controller: SavedPlacesController(store: savedStore)
        )
        var changes: [Int] = []
        model.onPlacesChanged = { changes.append($0.count) }

        model.open()
        #expect(model.isShowingList)
        model.close()
        #expect(!model.isShowingList)

        let firstPlace = RoutePlace.stop(store.stops[1], index: 1)
        model.beginNaming(firstPlace)
        #expect(model.placePendingName?.name == firstPlace.name)
        model.skipPendingName()
        #expect(model.placePendingName == nil)
        #expect(model.places.count == 1)
        #expect(model.places.first?.name == store.stops[1].name)
        #expect(model.places.first?.stopID == store.stops[1].id)
        #expect(model.isSaved(firstPlace))

        let secondPlace = RoutePlace.stop(store.stops[2], index: 2)
        model.beginNaming(secondPlace)
        model.commitPendingName(entered: "  Uni  ")
        #expect(model.places.last?.name == "Uni")
        #expect(model.places.last?.stopID == store.stops[2].id)

        let firstID = try #require(model.places.first?.id)
        model.handleBookmark(firstPlace)
        #expect(model.pendingRemoval?.title == String(localized: "Remove \(model.places[0].name) from saved places?"))
        #expect(model.places.count == 2, "removal waits for confirmation")
        model.cancelPendingRemoval()
        #expect(model.pendingRemoval == nil)
        #expect(model.places.count == 2)

        model.requestRemoval(ids: [firstID, model.places[1].id])
        #expect(model.pendingRemoval?.title == String(localized: "Remove \(2) places?"))
        #expect(model.confirmPendingRemoval())
        #expect(model.places.isEmpty, "a batch deletion asks once and then removes all")
        #expect(!model.confirmPendingRemoval())
        #expect(changes == [1, 2, 0])
    }

    @Test("Saved-place view model supports rename and move")
    func savedPlacesRenameAndMove() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { cleanUp(suiteName) }
        let store = try fixtureStore()
        let savedStore = SavedPlacesStore(defaults: defaults)
        let model = SavedPlacesViewModel(
            store: store,
            controller: SavedPlacesController(store: savedStore)
        )

        for index in 1...3 {
            model.beginNaming(.stop(store.stops[index], index: index))
            model.commitPendingName(entered: "Place \(index)")
        }
        let firstID = try #require(model.places.first?.id)
        model.rename(id: firstID, to: "  Home  ")
        #expect(model.places.first?.name == "Home")
        model.move(from: IndexSet(integer: 2), to: 0)
        #expect(model.places.first?.name == "Place 3")
        #expect(model.places.last?.name == "Place 2")
    }
}
