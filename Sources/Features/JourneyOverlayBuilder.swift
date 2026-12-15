import Foundation
import CoreLocation

/// Builds the map overlay for a transit journey from already-resolved walking
/// routes. A walk leg is never drawn from the planner's two-point estimate:
/// while its route is loading (or if MapKit could not find one) there is no
/// walk segment at all. Short dashed connectors are accepted only when
/// `WalkingRouter` produced an approximate fallback after retries failed.
enum JourneyOverlayBuilder {
    static func makeOverlay(
        for journey: TransitJourney,
        walkingRoutes: [String: WalkingRoute],
        store: TransitStore
    ) -> DirectionsOverlay {
        var segments: [DirectionsOverlay.Segment] = []
        for (index, leg) in journey.legs.enumerated() {
            if leg.kind == .ride {
                appendRideOverlay(for: leg, index: index, store: store, into: &segments)
            } else {
                guard let route = walkingRoutes[leg.id], route.isDrawable else { continue }
                segments.append(DirectionsOverlay.Segment(
                    id: "\(index)-\(leg.id)",
                    coordinates: route.coordinates,
                    style: .walking(approximate: route.isApproximate)
                ))
            }
        }
        return DirectionsOverlay(id: "journey-\(journey.id)", segments: segments)
    }

    /// A ride produces two overlays in its line colour: the whole shape at 40%
    /// and the rider's boarding-to-alighting segment at full strength. The
    /// renderer adds a white casing under the second one.
    private static func appendRideOverlay(
        for leg: TransitJourneyLeg,
        index: Int,
        store: TransitStore,
        into segments: inout [DirectionsOverlay.Segment]
    ) {
        guard let routeIndex = leg.routeIndex, let direction = leg.direction else { return }
        let color = RouteColor.forRouteIndex(routeIndex, store: store) ?? RouteColor.palette[0]
        let fullLine = store.directions(for: routeIndex)
            .first { $0.direction == direction }?
            .shape ?? []

        if fullLine.count >= 2 {
            segments.append(DirectionsOverlay.Segment(
                id: "\(index)-full-\(leg.id)",
                coordinates: fullLine,
                style: .transit(color: color, role: .fullLine)
            ))
        }
        if leg.coordinates.count >= 2 {
            segments.append(DirectionsOverlay.Segment(
                id: "\(index)-leg-\(leg.id)",
                coordinates: leg.coordinates,
                style: .transit(color: color, role: .userLeg)
            ))
        }
    }
}
