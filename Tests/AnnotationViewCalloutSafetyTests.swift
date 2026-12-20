import MapKit
import UIKit
import XCTest
@testable import HowToGo

/// Regression test for the Round 11 callout crash.
///
/// `BusStopNumberedView` set both `canShowCallout = true` and
/// `layer.masksToBounds = true`, which MapKit forbids and crashes with:
///   "<…BusStopNumberedView …> cannot show callout with clipsToBounds enabled"
///
/// Round 11 already opens its own glass stop timing card from
/// `mapView(_:didSelect:)`, so no map annotation view needs the built-in
/// callout. This test pins that every annotation view used on the map
/// satisfies: not (canShowCallout && (clipsToBounds || layer.masksToBounds)).
@MainActor
final class AnnotationViewCalloutSafetyTests: XCTestCase {
    func testNoClippedCalloutViews() throws {
        let views: [MKAnnotationView] = [
            PersonAnnotationView(annotation: nil, reuseIdentifier: PersonAnnotationView.reuseIdentifier),
            StationBadgeView(annotation: nil, reuseIdentifier: StationBadgeView.reuseIdentifier),
            BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier),
            StationClusterView(annotation: nil, reuseIdentifier: StationClusterView.reuseIdentifier),
            StopLabelView(annotation: nil, reuseIdentifier: StopLabelView.reuseIdentifier),
            TransferWalkAnnotationView(annotation: nil, reuseIdentifier: TransferWalkAnnotationView.reuseIdentifier),
            VehicleAnnotationView(annotation: nil, reuseIdentifier: VehicleAnnotationView.reuseIdentifier),
            // The place/destination marker is a stock MKMarkerAnnotationView.
            MKMarkerAnnotationView(annotation: nil, reuseIdentifier: "StopAnnotationView"),
        ]

        for view in views {
            let clips = view.clipsToBounds || view.layer.masksToBounds
            XCTAssertFalse(
                view.canShowCallout && clips,
                "\(type(of: view)) must not show a built-in callout while clipping its bounds " +
                "(canShowCallout=\(view.canShowCallout), clipsToBounds=\(view.clipsToBounds), " +
                "layer.masksToBounds=\(view.layer.masksToBounds))"
            )
        }
    }
}
