import Foundation
import CoreLocation

/// One destination the rider picked from search recently. Kept only on this
/// device (outside the shared App Group) so widgets and the watch never see it.
struct RecentSearch: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let subtitle: String?
    let latitude: Double
    let longitude: Double
    /// GTFS stop id only when this was a transit stop, so a rebuilt destination
    /// keeps its stop identity across feed refreshes.
    let stopID: String?
    var searchedAt: Date

    init(
        id: String = UUID().uuidString,
        name: String,
        subtitle: String? = nil,
        latitude: Double,
        longitude: Double,
        stopID: String? = nil,
        searchedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
        self.stopID = stopID
        self.searchedAt = searchedAt
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func matches(stopID otherStopID: String?, coordinate otherCoordinate: CLLocationCoordinate2D) -> Bool {
        if let stopID, let otherStopID, stopID == otherStopID { return true }
        let lhs = CLLocation(latitude: latitude, longitude: longitude)
        let rhs = CLLocation(latitude: otherCoordinate.latitude, longitude: otherCoordinate.longitude)
        return lhs.distance(from: rhs) <= 20
    }
}

extension RecentSearch {
    /// Rebuilds a searchable destination against the current transit bundle.
    func routePlace(in store: TransitStore) -> RoutePlace {
        let stopIndex = stopID.flatMap { id in
            store.stops.firstIndex { $0.id == id }
        }
        if let stopIndex, stopID != nil {
            return RoutePlace(
                id: "recent-\(id)",
                name: name,
                subtitle: subtitle,
                coordinate: coordinate,
                stopIndex: stopIndex,
                isTransitStop: true
            )
        }
        return RoutePlace(
            id: "recent-\(id)",
            name: name,
            subtitle: subtitle,
            coordinate: coordinate,
            stopIndex: store.nearestStopIndex(to: coordinate),
            isTransitStop: false
        )
    }
}
