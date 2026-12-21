import MapKit

/// Map layers offered by the map controls. Standard keeps the transit-first
/// street map; hybrid and imagery let the rider check the satellite context.
enum MapLayerOption: String, CaseIterable, Identifiable, Sendable {
    case standard
    case hybrid
    case satellite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return String(localized: "Standard")
        case .hybrid: return String(localized: "Hybrid")
        case .satellite: return String(localized: "Satellite")
        }
    }

    var symbolName: String {
        switch self {
        case .standard: return "map"
        case .hybrid: return "square.stack.3d.up"
        case .satellite: return "globe.americas"
        }
    }
}

/// Pure camera/configuration decisions for the UIKit map bridge. Keeping these
/// out of `TransitMapView.Coordinator` makes the 2D/3D and layer behavior
/// testable without a live map view.
///
/// The app keeps `MKMapView` instead of SwiftUI `Map` because the map needs
/// custom `MKOverlayRenderer` styling (cased route lines), custom annotation
/// views, clustering and visible-region diffing, plus direct camera/pitch
/// control for the 2D/3D toggle and journey fitting.
enum MapCameraHelper {
    /// A pitched, realistic camera mirrors the Apple Maps 3D view.
    static let threeDPitch: CGFloat = 60

    static func pitch(is3D: Bool) -> CGFloat {
        is3D ? threeDPitch : 0
    }

    static func elevationStyle(is3D: Bool) -> MKMapConfiguration.ElevationStyle {
        is3D ? .realistic : .flat
    }

    /// True for a finite coordinate inside the valid latitude/longitude range.
    /// Guards every MapKit camera/annotation call against NaN or ±infinity.
    static func isValidCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        coordinate.latitude.isFinite
            && coordinate.longitude.isFinite
            && CLLocationCoordinate2DIsValid(coordinate)
    }

    /// Returns a copy of the current camera with only its pitch changed, so
    /// toggling 2D/3D keeps the rider's centre, zoom, rotation and region.
    static func camera(from current: MKMapCamera, is3D: Bool) -> MKMapCamera {
        let copy = (current.copy() as? MKMapCamera) ?? MKMapCamera()
        copy.centerCoordinate = current.centerCoordinate
        copy.centerCoordinateDistance = current.centerCoordinateDistance
        copy.heading = current.heading
        copy.pitch = pitch(is3D: is3D)
        return copy
    }

    static func centeredCamera(
        at coordinate: CLLocationCoordinate2D,
        distance: CLLocationDistance,
        heading: CLLocationDirection = 0,
        is3D: Bool
    ) -> MKMapCamera {
        MKMapCamera(
            lookingAtCenter: coordinate,
            fromDistance: distance,
            pitch: pitch(is3D: is3D),
            heading: heading
        )
    }

    /// Moves the look-at centre while preserving the rider's zoom, heading
    /// and chosen pitch. Used by the throttled follow camera so it never
    /// resets a 3D view or fights a pinch-zoom.
    static func camera(from current: MKMapCamera, centeredAt coordinate: CLLocationCoordinate2D) -> MKMapCamera {
        let copy = (current.copy() as? MKMapCamera) ?? MKMapCamera()
        guard isValidCoordinate(coordinate) else { return copy }
        copy.centerCoordinate = coordinate
        copy.centerCoordinateDistance = current.centerCoordinateDistance
        copy.heading = current.heading
        copy.pitch = current.pitch
        return copy
    }

    /// True when the map's camera pitch no longer matches the chosen 2D/3D
    /// mode. MapKit resets pitch when a fitted rect or region is applied, so
    /// the delegate restores only the pitch and leaves the fitted centre and
    /// zoom alone.
    static func needsPitchRestore(currentPitch: CGFloat, is3D: Bool) -> Bool {
        guard is3D else { return false }
        return abs(currentPitch - pitch(is3D: true)) > 0.5
    }

    static func configuration(for style: MapLayerOption, is3D: Bool) -> MKMapConfiguration {
        let elevation = elevationStyle(is3D: is3D)
        switch style {
        case .standard:
            let configuration = MKStandardMapConfiguration(elevationStyle: elevation)
            configuration.pointOfInterestFilter = .excludingAll
            return configuration
        case .hybrid:
            let configuration = MKHybridMapConfiguration(elevationStyle: elevation)
            configuration.pointOfInterestFilter = .excludingAll
            return configuration
        case .satellite:
            return MKImageryMapConfiguration(elevationStyle: elevation)
        }
    }
}
