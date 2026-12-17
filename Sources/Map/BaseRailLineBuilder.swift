import CoreLocation

/// Simplifies and de-duplicates the faint base rail overlay. The bundled feed
/// carries dense GTFS shapes and often repeats the same shape for both
/// directions; drawing every vertex on every route is wasted GPU work.
enum BaseRailLineBuilder {
    /// Minimum spacing kept between consecutive points in metres.
    static let simplificationMetres: CLLocationDistance = 28

    /// Keeps the first and last point and only adds a point when it is at
    /// least `minimumDistance` from the last kept one.
    static func simplified(
        _ coordinates: [CLLocationCoordinate2D],
        minimumDistance: CLLocationDistance = simplificationMetres
    ) -> [CLLocationCoordinate2D] {
        guard coordinates.count > 2 else { return coordinates }
        let threshold = max(1, minimumDistance)
        var result: [CLLocationCoordinate2D] = [coordinates[0]]
        var lastKept = coordinates[0]
        for coordinate in coordinates.dropFirst().dropLast() {
            let distance = CLLocation(latitude: lastKept.latitude, longitude: lastKept.longitude)
                .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
            if distance >= threshold {
                result.append(coordinate)
                lastKept = coordinate
            }
        }
        if let last = coordinates.last,
           CLLocation(latitude: lastKept.latitude, longitude: lastKept.longitude)
            .distance(from: CLLocation(latitude: last.latitude, longitude: last.longitude)) > 0.5 {
            result.append(last)
        } else if result.count > 1 {
            result[result.count - 1] = coordinates[coordinates.count - 1]
        }
        return result
    }

    /// One de-duplicated, simplified geometry per physical rail shape. Shapes
    /// are keyed by rounded endpoints (order-insensitive) so the return
    /// direction of the same line does not double the overlay count.
    static func shapes(
        routes: [TransitRoute],
        directions: [[RouteDirection]],
        minimumDistance: CLLocationDistance = simplificationMetres
    ) -> [BaseRailShape] {
        var seen = Set<String>()
        var result: [BaseRailShape] = []
        for (routeIndex, route) in routes.enumerated()
        where StationLayout.isRailLikeMode(route.mode) {
            guard directions.indices.contains(routeIndex) else { continue }
            for direction in directions[routeIndex] where direction.shape.count > 1 {
                guard let first = direction.shape.first, let last = direction.shape.last else { continue }
                let key = "\(routeIndex)-\(endpointKey(first))-\(endpointKey(last))"
                let reverseKey = "\(routeIndex)-\(endpointKey(last))-\(endpointKey(first))"
                if key == reverseKey {
                    guard seen.insert(key).inserted else { continue }
                } else {
                    guard !seen.contains(key), !seen.contains(reverseKey) else { continue }
                    seen.insert(key)
                    seen.insert(reverseKey)
                }
                let simplified = simplified(direction.shape, minimumDistance: minimumDistance)
                guard simplified.count > 1 else { continue }
                result.append(
                    BaseRailShape(
                        routeIndex: routeIndex,
                        coordinates: simplified
                    )
                )
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.routeIndex != rhs.routeIndex { return lhs.routeIndex < rhs.routeIndex }
            return lhs.coordinates.count < rhs.coordinates.count
        }
    }

    private static func endpointKey(_ coordinate: CLLocationCoordinate2D) -> String {
        let latitude = Int((coordinate.latitude * 10_000).rounded())
        let longitude = Int((coordinate.longitude * 10_000).rounded())
        return "\(latitude),\(longitude)"
    }
}

struct BaseRailShape: Sendable {
    let routeIndex: Int
    let coordinates: [CLLocationCoordinate2D]
}
