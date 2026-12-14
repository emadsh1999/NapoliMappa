import MapKit

final class PersonAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    var title: String? { "You" }

    init(coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
        super.init()
    }
}

final class VehicleAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    dynamic var title: String?
    let vehicleID: String
    let mode: TransitMode
    let routeShortName: String
    let isRealtime: Bool
    let color: RouteColor

    init(
        vehicleID: String,
        coordinate: CLLocationCoordinate2D,
        mode: TransitMode,
        routeShortName: String,
        isRealtime: Bool,
        color: RouteColor
    ) {
        self.vehicleID = vehicleID
        self.coordinate = coordinate
        self.mode = mode
        self.routeShortName = routeShortName
        self.isRealtime = isRealtime
        self.color = color
        self.title = "\(mode.displayName) \(routeShortName)"
        super.init()
    }
}

/// The stop the user chose as their waiting point or destination.
final class StopAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    dynamic var title: String?
    let isDestination: Bool

    init(coordinate: CLLocationCoordinate2D, title: String, isDestination: Bool) {
        self.coordinate = coordinate
        self.title = title
        self.isDestination = isDestination
        super.init()
    }
}
