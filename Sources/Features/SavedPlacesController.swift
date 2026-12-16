import Foundation
import Observation

/// Saved-place edits the UI is allowed to make. Deletes stay pending until
/// `confirmPendingRemoval()`; naming skip and an empty field share one path.
@MainActor
@Observable
final class SavedPlacesController {
    let store: SavedPlacesStore
    private(set) var places: [SavedPlace]
    var pendingRemoval: SavedPlaceRemoval?
    var placePendingName: RoutePlace?
    var onPlacesChanged: (([SavedPlace]) -> Void)?

    init(store: SavedPlacesStore) {
        self.store = store
        places = store.places
    }

    func savedPlace(matching place: RoutePlace, stopID: String?) -> SavedPlace? {
        store.savedPlace(matching: place, stopID: stopID)
    }

    func isSaved(_ place: RoutePlace, stopID: String?) -> Bool {
        savedPlace(matching: place, stopID: stopID) != nil
    }

    /// Bookmark on an unsaved place opens the name sheet. Bookmark on a saved
    /// place asks before removing it.
    func handleBookmark(_ place: RoutePlace, stopID: String?) {
        if let existing = savedPlace(matching: place, stopID: stopID) {
            requestRemoval(ids: [existing.id])
        } else {
            placePendingName = place
        }
    }

    @discardableResult
    func commitName(entered: String, stopID: String?) -> SavedPlace? {
        guard let place = placePendingName else { return nil }
        let saved = store.add(place, stopID: stopID, enteredName: entered)
        placePendingName = nil
        refresh()
        return saved
    }

    func skipNaming(stopID: String?) {
        _ = commitName(entered: "", stopID: stopID)
    }

    func cancelNaming() {
        placePendingName = nil
    }

    func requestRemoval(ids: [String]) {
        pendingRemoval = SavedPlaceRemoval.make(ids: ids, places: places)
    }

    /// Returns false when nothing was waiting to be confirmed, so a delete
    /// cannot happen without a prior request.
    @discardableResult
    func confirmPendingRemoval() -> Bool {
        guard let pending = pendingRemoval else { return false }
        for id in pending.ids {
            store.delete(id: id)
        }
        pendingRemoval = nil
        refresh()
        return true
    }

    func cancelPendingRemoval() {
        pendingRemoval = nil
    }

    func rename(id: String, to name: String) {
        store.rename(id: id, to: name)
        refresh()
    }

    func move(from source: IndexSet, to destination: Int) {
        store.move(from: source, to: destination)
        refresh()
    }

    private func refresh() {
        places = store.places
        onPlacesChanged?(places)
    }
}
