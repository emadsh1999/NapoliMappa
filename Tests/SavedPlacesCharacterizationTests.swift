import Testing
import Foundation
import CoreLocation
@testable import HowToGo

/// Characterization tests for the saved-places and deep-link glue that moves
/// into `SavedPlacesCoordinator`. The saved-place state itself stays in the
/// existing `SavedPlacesViewModel` / `SavedPlacesController`.
@Suite("Saved places glue characterization")
@MainActor
struct SavedPlacesCharacterizationTests {
    private func makeTempDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "SavedPlacesCharacterizationTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func makeModel(
        withSavedPlaceNamed name: String? = nil
    ) throws -> (model: AppModel, viewModel: SavedPlacesViewModel, saved: SavedPlace?, store: TransitStore) {
        let (defaults, suite) = try makeTempDefaults()
        let store = TransitStore.shared
        let controller = SavedPlacesController(store: SavedPlacesStore(defaults: defaults))
        let viewModel = SavedPlacesViewModel(store: store, controller: controller)
        var saved: SavedPlace?
        if let name {
            let stop = try #require(store.stops.first)
            viewModel.beginNaming(.stop(stop, index: 0))
            viewModel.commitPendingName(entered: name)
            saved = viewModel.places.first
        }
        let model = AppModel(preview: true, savedPlacesModel: viewModel)
        // Keep the temporary defaults alive for the test body; the model holds
        // the same view model/controller for the whole test.
        _ = suite
        return (model, viewModel, saved, store)
    }

    @Test("A saved-place deep link routes through the destination flow and focuses the map")
    func savedPlaceDeepLinkRoutes() throws {
        let (model, viewModel, savedPlace, _) = try makeModel(withSavedPlaceNamed: "Dante")
        let saved = try #require(savedPlace)
        let url = try #require(SavedPlaceLink.url(for: saved.id))
        let token = model.mapFocusToken
        model.closeDirections()
        viewModel.open()

        #expect(model.handleDeepLink(url))

        #expect(!viewModel.isShowingList)
        #expect(model.isShowingDirections)
        let destination = try #require(model.destinationPlace)
        #expect(destination.name == "Dante")
        #expect(destination.id == "saved-\(saved.id)")
        #expect(abs(destination.coordinate.latitude - saved.latitude) < 0.000_001)
        #expect(abs(destination.coordinate.longitude - saved.longitude) < 0.000_001)
        #expect(model.destinationName == "Dante")
        #expect(model.mapFocusToken == token + 1)
    }

    @Test("A deep link to a deleted saved place opens the saved list; unrelated URLs are ignored")
    func deletedAndInvalidDeepLinks() throws {
        let (model, viewModel, _, _) = try makeModel()
        let token = model.mapFocusToken
        let deletedURL = try #require(SavedPlaceLink.url(for: "deleted-place"))
        let invalidURL = try #require(URL(string: "https://example.com/route?saved=x"))

        #expect(model.handleDeepLink(deletedURL))
        #expect(viewModel.isShowingList)
        #expect(model.mapFocusToken == token)
        #expect(!model.isShowingDirections)

        viewModel.close()
        #expect(!model.handleDeepLink(invalidURL))
        #expect(!viewModel.isShowingList)

        // A trip link is only accepted when a journey is loaded.
        model.selectPlace(.mapItem(
            name: "Piazza",
            subtitle: nil,
            coordinate: CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25),
            nearestStopIndex: nil
        ))
        #expect(model.selectedJourney == nil)
        #expect(!model.handleDeepLink(TripActivityLink.url))
    }

    @Test("Opening saved places closes the search card and picker first")
    func openSavedPlacesClosesOtherSurfaces() throws {
        let (model, viewModel, _, _) = try makeModel()

        model.openSearch()
        #expect(model.searchModel.isShowingSearch)
        model.openPicker()
        #expect(model.isShowingPicker)

        model.openSavedPlaces()

        #expect(viewModel.isShowingList)
        #expect(!model.searchModel.isShowingSearch)
        #expect(!model.isShowingPicker)
    }
}
