import Foundation
import Observation

/// Saved-place presentation state that used to live in `AppModel`: the list,
/// the optional naming sheet and the delete confirmations. The view model adds
/// the store lookup that turns a `RoutePlace` into its stable GTFS stop id and
/// wraps `SavedPlacesController`, which keeps the edit rules testable.
@MainActor
@Observable
final class SavedPlacesViewModel {
    let store: TransitStore
    let controller: SavedPlacesController

    /// Whether the full saved-places sheet (or side panel) is presented.
    var isShowingList = false

    init(
        store: TransitStore,
        controller: SavedPlacesController? = nil
    ) {
        self.store = store
        self.controller = controller ?? SavedPlacesController(store: SavedPlacesStore())
    }

    var places: [SavedPlace] { controller.places }

    var onPlacesChanged: (([SavedPlace]) -> Void)? {
        get { controller.onPlacesChanged }
        set { controller.onPlacesChanged = newValue }
    }

    var placePendingName: RoutePlace? {
        get { controller.placePendingName }
        set { controller.placePendingName = newValue }
    }

    var pendingRemoval: SavedPlaceRemoval? {
        controller.pendingRemoval
    }

    private func stopID(for place: RoutePlace) -> String? {
        guard let index = place.stopIndex else { return nil }
        return store.stop(at: index)?.id
    }

    func savedPlace(matching place: RoutePlace) -> SavedPlace? {
        guard !places.isEmpty else { return nil }
        return controller.savedPlace(matching: place, stopID: stopID(for: place))
    }

    func isSaved(_ place: RoutePlace) -> Bool {
        savedPlace(matching: place) != nil
    }

    /// Bookmark on an unsaved place opens the optional name sheet; bookmark on
    /// a saved place asks before removing it.
    func handleBookmark(_ place: RoutePlace) {
        controller.handleBookmark(place, stopID: stopID(for: place))
    }

    func commitPendingName(entered: String) {
        let stopID = controller.placePendingName.flatMap { stopID(for: $0) }
        _ = controller.commitName(entered: entered, stopID: stopID)
    }

    func skipPendingName() {
        let stopID = controller.placePendingName.flatMap { stopID(for: $0) }
        controller.skipNaming(stopID: stopID)
    }

    func cancelPendingName() {
        controller.cancelNaming()
    }

    /// Starts the optional naming step for a place, for example after a pin
    /// drop or a search result. The place itself stays in `AppModel`.
    func beginNaming(_ place: RoutePlace) {
        controller.placePendingName = place
    }

    func rename(id: String, to name: String) {
        controller.rename(id: id, to: name)
    }

    func requestRemoval(ids: [String]) {
        controller.requestRemoval(ids: ids)
    }

    @discardableResult
    func confirmPendingRemoval() -> Bool {
        controller.confirmPendingRemoval()
    }

    func cancelPendingRemoval() {
        controller.cancelPendingRemoval()
    }

    func move(from source: IndexSet, to destination: Int) {
        controller.move(from: source, to: destination)
    }

    func open() {
        isShowingList = true
    }

    func close() {
        isShowingList = false
    }
}
