import MapKit
import UIKit

/// Draws a rider's transit segment with a thin white casing, then the line in
/// its route colour. Full-line segments use the stock renderer at 40% alpha.
final class TransitPolylineRenderer: MKPolylineRenderer {
    var role: TransitOverlayRole = .userLeg

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard role == .userLeg else {
            super.draw(mapRect, zoomScale: zoomScale, in: context)
            return
        }
        if path == nil { createPath() }
        guard let path else { return }

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // Casing: a few points wider than the coloured stroke.
        context.addPath(path)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.95).cgColor)
        context.setLineWidth((lineWidth + 4) / zoomScale)
        context.strokePath()

        context.addPath(path)
        context.setStrokeColor((strokeColor ?? .black).cgColor)
        context.setLineWidth(lineWidth / zoomScale)
        context.strokePath()

        context.restoreGState()
    }
}
