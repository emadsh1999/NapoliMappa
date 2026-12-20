import Foundation

/// Architecture note: transit lines are drawn strictly on demand.
///
/// At launch and while the map is idle there is no base rail layer and no
/// transit polyline of any kind. A line appears only while the rider has a
/// chosen line, journey or trip selected:
/// - a chosen line draws its whole shape in the line's colour at a light tint;
/// - a journey/trip draws the builder's overlay, where the whole line is the
///   same light tint and the rider's focused leg is the strong opaque colour.
/// Clearing the selection produces `nil`, which removes every line overlay.
/// The overlay id is stable for identical inputs so a 1-second refresh tick or
/// vehicle poll never rebuilds overlays.
enum MapLineOverlayPlanner {
    static func overlay(
        selectedRouteIndex: Int?,
        selectedDirection: RouteDirection?,
        store: TransitStore,
        directionsOverlay: DirectionsOverlay?
    ) -> DirectionsOverlay? {
        if let directionsOverlay {
            return directionsOverlay
        }
        guard let direction = selectedDirection,
              direction.shape.count >= 2 else {
            return nil
        }
        let routeIndex = selectedRouteIndex ?? direction.routeIndex
        let color = RouteColor.forRouteIndex(routeIndex, store: store) ?? RouteColor.palette[0]
        return DirectionsOverlay(
            id: "line-\(routeIndex)-\(direction.id)",
            segments: [
                DirectionsOverlay.Segment(
                    id: "line-\(direction.id)",
                    coordinates: direction.shape,
                    style: .transit(color: color, role: .fullLine)
                )
            ]
        )
    }
}
