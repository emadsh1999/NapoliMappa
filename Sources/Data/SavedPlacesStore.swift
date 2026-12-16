import Foundation
import CoreLocation

/// Persists the rider's saved places as JSON in the shared App Group.
/// `onChange` lets the app mirror the list into published state; the widgets
/// read the same defaults directly.
final class SavedPlacesStore {
    static let appGroupID = SavedPlaceStorage.appGroupID
    static let storageKey = SavedPlaceStorage.storageKey

    private let defaults: UserDefaults
    private(set) var places: [SavedPlace] = []
    var onChange: (([SavedPlace]) -> Void)?

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? Self.sharedDefaults
        load()
    }

    /// The App Group suite is the shared store. If the entitlement is not
    /// available (for example an unsigned simulator build) the app still works
    /// with its own defaults; the widget then simply has nothing to show.
    static var sharedDefaults: UserDefaults {
        SavedPlaceStorage.sharedDefaults
    }

    @discardableResult
    func add(_ place: RoutePlace, stopID: String?, enteredName: String? = nil) -> SavedPlace {
        if let existing = places.first(where: {
            $0.matches(stopID: stopID, coordinate: place.coordinate)
        }) {
            return existing
        }
        let fallback = SavedPlaceName.fallback(placeName: place.name, addressLine: place.subtitle)
        let name = SavedPlaceName.resolved(entered: enteredName ?? "", fallback: fallback)
        let saved = SavedPlace(
            name: name,
            subtitle: place.subtitle,
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude,
            stopID: stopID
        )
        places.append(saved)
        commit()
        return saved
    }

    @discardableResult
    func add(_ saved: SavedPlace) -> SavedPlace {
        if let existing = places.first(where: {
            $0.matches(stopID: saved.stopID, coordinate: saved.coordinate)
        }) {
            return existing
        }
        places.append(saved)
        commit()
        return saved
    }

    func savedPlace(matching place: RoutePlace, stopID: String?) -> SavedPlace? {
        places.first { $0.matches(stopID: stopID, coordinate: place.coordinate) }
    }

    func rename(id: String, to name: String) {
        guard let index = places.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let limited = SavedPlaceName.resolved(entered: trimmed, fallback: places[index].name)
        places[index].name = limited
        commit()
    }

    func delete(id: String) {
        guard let index = places.firstIndex(where: { $0.id == id }) else { return }
        places.remove(at: index)
        commit()
    }

    func move(from source: IndexSet, to destination: Int) {
        let moving = source.sorted().compactMap { places.indices.contains($0) ? places[$0] : nil }
        guard !moving.isEmpty else { return }
        var remaining = places
        for index in source.sorted(by: >) where remaining.indices.contains(index) {
            remaining.remove(at: index)
        }
        let removedBeforeDestination = source.filter { $0 < destination }.count
        let insertion = min(max(destination - removedBeforeDestination, 0), remaining.count)
        remaining.insert(contentsOf: moving, at: insertion)
        places = remaining
        commit()
    }

    func reload() {
        load()
        onChange?(places)
    }

    private func load() {
        places = SavedPlaceStorage.load(from: defaults)
    }

    private func commit() {
        SavedPlaceStorage.save(places, to: defaults)
        onChange?(places)
    }
}
