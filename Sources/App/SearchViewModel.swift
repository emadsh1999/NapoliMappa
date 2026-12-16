import Foundation
import Observation
import CoreLocation

/// Search state that used to live in `AppModel`: the search card's query and
/// suggestion lifecycle, plus the on-device recent searches list. It never
/// performs navigation itself; `AppModel` still decides what a chosen place
/// means for the map and directions.
@MainActor
@Observable
final class SearchViewModel {
    let store: TransitStore
    let recents: RecentSearchesStore
    private let finder: PlaceSearchModel

    /// True while the search card is showing the search field and recents.
    var isShowingSearch = false
    var query: String
    private(set) var isResolving = false
    var resolveFailed = false

    init(
        store: TransitStore,
        recents: RecentSearchesStore? = nil,
        initialQuery: String? = nil
    ) {
        self.store = store
        self.recents = recents ?? RecentSearchesStore()
        self.finder = PlaceSearchModel(store: store)
        self.query = initialQuery ?? ProcessInfo.processInfo.environment["DEMO_QUERY"] ?? ""
    }

    // MARK: Query and suggestions

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var suggestions: [PlaceSuggestion] { finder.suggestions }
    var isSearchingSuggestions: Bool { finder.isSearching }

    func updateSuggestions(near coordinate: CLLocationCoordinate2D?) {
        finder.update(query: query, near: coordinate)
    }

    /// Clears the field and any in-flight resolution state.
    func resetQuery(near coordinate: CLLocationCoordinate2D?) {
        query = ""
        resolveFailed = false
        isResolving = false
        finder.update(query: "", near: coordinate)
    }

    /// Starts resolving a suggestion. Returns false while another resolution is
    /// already running so double taps cannot race.
    func beginResolving() -> Bool {
        guard !isResolving else { return false }
        isResolving = true
        resolveFailed = false
        return true
    }

    func resolve(_ suggestion: PlaceSuggestion) async -> RoutePlace? {
        await finder.resolve(suggestion)
    }

    func finishResolving(failed: Bool = false) {
        isResolving = false
        resolveFailed = failed
    }

    // MARK: Recent searches

    var recentItems: [RecentSearch] { recents.items }

    func refreshRecents(at date: Date? = nil) {
        recents.refresh(at: date)
    }

    func purgeExpiredRecents(at date: Date? = nil) {
        recents.purgeExpired(at: date)
    }

    /// Records a destination the rider picked from search. Only transit stops
    /// keep a GTFS id; everything else is matched by coordinate. Kept outside
    /// the App Group so widgets and the watch never read it.
    func recordRecent(_ place: RoutePlace, at date: Date? = nil) {
        let stopID: String? = place.isTransitStop
            ? place.stopIndex.flatMap { store.stop(at: $0)?.id }
            : nil
        recents.record(place, stopID: stopID, at: date)
    }

    func deleteRecent(id: String) {
        recents.delete(id: id)
    }

    func clearRecents() {
        recents.clear()
    }

    /// Opens the search card and drops any expired recent rows first.
    func open() {
        recents.purgeExpired()
        isShowingSearch = true
    }

    func close() {
        isShowingSearch = false
    }
}
