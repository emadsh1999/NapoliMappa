import Foundation
import CoreLocation

/// Builds the map overlay for a transit journey from already-resolved walking
/// routes. A walk leg is never drawn from the planner's two-point estimate:
/// while its route is loading there is no walk segment yet. Once MapKit has
/// answered, real street geometry is drawn dashed; when MapKit failed after
/// its retry, the explicit two-point dotted fallback from `WalkingRouter` is
/// drawn and labelled approximate in the itinerary.
enum JourneyOverlayBuilder {
    /// Stable prefix used by `AppModel` to tell whether the current overlay
    /// belongs to a journey. The focus and revision suffix make the map redraw
    /// when the focused leg, walk geometry or refinement state changes.
    static func overlayPrefix(journeyID: String) -> String {
        "journey-\(journeyID)-focus-"
    }

    static func makeOverlay(
        for journey: TransitJourney,
        walkingRoutes: [String: WalkingRoute],
        store: TransitStore,
        focusedLegID: String? = nil,
        revision: Int = 0
    ) -> DirectionsOverlay {
        let focusID = focusedLegID.flatMap { id in
            journey.rideLegs.contains { $0.id == id } ? id : nil
        } ?? journey.rideLegs.first?.id

        var segments: [DirectionsOverlay.Segment] = []
        for (index, leg) in journey.legs.enumerated() {
            if leg.kind == .ride {
                appendRideOverlay(
                    for: leg,
                    index: index,
                    store: store,
                    role: leg.id == focusID ? .userLeg : .otherLeg,
                    into: &segments
                )
            } else {
                guard let route = walkingRoutes[leg.id], route.isDrawable else { continue }
                segments.append(DirectionsOverlay.Segment(
                    id: "\(index)-\(leg.id)",
                    coordinates: route.coordinates,
                    style: .walking(approximate: route.isApproximate)
                ))
            }
        }
        return DirectionsOverlay(
            id: "\(overlayPrefix(journeyID: journey.id))\(focusID ?? "all")-r\(revision)",
            segments: segments
        )
    }

    /// A ride produces two overlays in its line colour: the whole shape at 40%
    /// and the rider's boarding-to-alighting segment. The focused leg is
    /// drawn strongest with a white casing; other ride legs stay coloured but
    /// recede so the highlighted line follows the current leg.
    private static func appendRideOverlay(
        for leg: TransitJourneyLeg,
        index: Int,
        store: TransitStore,
        role: TransitOverlayRole,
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
                style: .transit(color: color, role: role)
            ))
        }
    }
}
