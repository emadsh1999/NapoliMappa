import Foundation
import Observation
@preconcurrency import MapKit
import CoreLocation

struct PlaceSuggestion: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let stopIndex: Int?
    fileprivate let completion: MKLocalSearchCompletion?

    var isTransitStop: Bool { stopIndex != nil }
}

/// Combines the bundled Naples stop index with MapKit's local search so users
/// can type a street address, a landmark or a stop name.
@MainActor
@Observable
final class PlaceSearchModel: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var suggestions: [PlaceSuggestion] = []
    private(set) var isSearching = false

    private let store: TransitStore
    private let completer = MKLocalSearchCompleter()
    private var poiCompletions: [MKLocalSearchCompletion] = []
    private var localSuggestions: [PlaceSuggestion] = []

    init(store: TransitStore) {
        self.store = store
        super.init()
        completer.delegate = self
        completer.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 40.8518, longitude: 14.2681),
            latitudinalMeters: 34_000,
            longitudinalMeters: 34_000
        )
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(query: String, near coordinate: CLLocationCoordinate2D?) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2 else {
            localSuggestions = []
            poiCompletions = []
            suggestions = []
            completer.queryFragment = ""
            isSearching = false
            return
        }

        isSearching = true
        localSuggestions = localMatches(needle, near: coordinate)
        completer.queryFragment = needle
        publish()
    }

    func resolve(_ suggestion: PlaceSuggestion) async -> RoutePlace? {
        if let stopIndex = suggestion.stopIndex, let stop = store.stop(at: stopIndex) {
            return .stop(stop, index: stopIndex)
        }

        guard let completion = suggestion.completion else { return nil }
        let request = MKLocalSearch.Request(completion: completion)
        guard let response = try? await MKLocalSearch(request: request).start(),
              let item = response.mapItems.first else { return nil }

        let coordinate = item.placemark.coordinate
        let nearest = store.nearestStopIndex(to: coordinate)
        return .mapItem(
            name: item.name ?? suggestion.title,
            subtitle: suggestion.subtitle,
            coordinate: coordinate,
            nearestStopIndex: nearest
        )
    }

    private func localMatches(
        _ needle: String,
        near coordinate: CLLocationCoordinate2D?
    ) -> [PlaceSuggestion] {
        let reference = coordinate ?? CLLocationCoordinate2D(latitude: 40.8518, longitude: 14.2681)
        let target = CLLocation(latitude: reference.latitude, longitude: reference.longitude)

        let matches = store.stops.indices.compactMap { index -> (index: Int, distance: CLLocationDistance)? in
            let stop = store.stops[index]
            guard stop.name.localizedCaseInsensitiveContains(needle) else { return nil }
            let distance = target.distance(from: CLLocation(latitude: stop.latitude, longitude: stop.longitude))
            return (index, distance)
        }
        .sorted { $0.distance < $1.distance }

        var seenNames = Set<String>()
        var result: [PlaceSuggestion] = []
        for match in matches {
            guard let stop = store.stop(at: match.index) else { continue }
            let key = stop.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard seenNames.insert(key).inserted else { continue }
            result.append(PlaceSuggestion(
                id: "stop-\(stop.id)",
                title: stop.name,
                subtitle: String(localized: "Transit stop"),
                stopIndex: match.index,
                completion: nil
            ))
            if result.count >= 8 { break }
        }
        return result
    }

    private func publish() {
        // Places and addresses first: this is a normal map search, not a
        // "nearest station" picker. Matching stop names are only a fallback for
        // riders who explicitly type one.
        var combined: [PlaceSuggestion] = []
        var seenTitles = Set<String>()

        for completion in poiCompletions where !completion.title.isEmpty {
            let key = completion.title.lowercased()
            guard seenTitles.insert(key).inserted else { continue }
            combined.append(PlaceSuggestion(
                id: "poi-\(completion.title)-\(completion.subtitle)",
                title: completion.title,
                subtitle: completion.subtitle,
                stopIndex: nil,
                completion: completion
            ))
        }

        for suggestion in localSuggestions {
            let key = suggestion.title.lowercased()
            guard seenTitles.insert(key).inserted else { continue }
            combined.append(suggestion)
            if combined.count >= 12 { break }
        }

        suggestions = Array(combined.prefix(12))
        isSearching = false
    }

    // MARK: - MKLocalSearchCompleterDelegate

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        // MapKit delivers completer callbacks on the main queue; the isolation
        // assertion makes that contract explicit instead of hopping again.
        MainActor.assumeIsolated {
            poiCompletions = completer.results
            isSearching = false
            publish()
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            poiCompletions = []
            isSearching = false
            publish()
        }
    }
}
