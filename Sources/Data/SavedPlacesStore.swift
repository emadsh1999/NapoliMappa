import Foundation
import CoreLocation

/// Persists the rider's saved places as JSON in the shared App Group.
/// `onChange` lets the app mirror the list into published state; the widgets
/// read the same defaults directly.
final class SavedPlacesStore {
    static let appGroupID = "group.com.emad.howtogo"
    static let storageKey = "saved_places_v1"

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
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    @discardableResult
    func add(_ place: RoutePlace, stopID: String?) -> SavedPlace {
        if let existing = places.first(where: {
            $0.matches(stopID: stopID, coordinate: place.coordinate)
        }) {
            return existing
        }
        let saved = SavedPlace(place: place, stopID: stopID)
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
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = places.firstIndex(where: { $0.id == id }) else { return }
        places[index].name = trimmed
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
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([SavedPlace].self, from: data) else {
            places = []
            return
        }
        places = decoded
    }

    private func commit() {
        if let data = try? JSONEncoder().encode(places) {
            defaults.set(data, forKey: Self.storageKey)
        }
        onChange?(places)
    }
}
