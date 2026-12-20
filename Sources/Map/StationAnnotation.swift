import MapKit

/// A rail station on the map. The annotation carries the current journey role
/// and ring colours so the view can restyle in place when the selected leg
/// changes, without removing and re-adding annotations.
final class StationAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    dynamic var title: String?
    dynamic var subtitle: String?
    let stationIndex: Int
    let lines: [StationLine]
    var ringColors: [RouteColor]
    var role: StopRole
    var isSelected: Bool
    var isTapped = false
    var modeSymbol: String
    var modeName: String
    var importance: StationImportance

    init(
        coordinate: CLLocationCoordinate2D,
        stationIndex: Int,
        title: String?,
        subtitle: String?,
        lines: [StationLine],
        ringColors: [RouteColor],
        role: StopRole,
        isSelected: Bool,
        modeSymbol: String,
        modeName: String,
        importance: StationImportance
    ) {
        self.coordinate = coordinate
        self.stationIndex = stationIndex
        self.title = title
        self.subtitle = subtitle
        self.lines = lines
        self.ringColors = ringColors
        self.role = role
        self.isSelected = isSelected
        self.modeSymbol = modeSymbol
        self.modeName = modeName
        self.importance = importance
        super.init()
    }
}

/// An individual bus or trolleybus stop. These only exist while the rider has
/// chosen a surface line; every stop on that line is shown, with the boarding
/// and alighting stops emphasised. `numberLabel` is the position number within
/// the direction ("3", or "3 · 17" when a loop stop appears twice).
final class BusStopAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    dynamic var title: String?
    dynamic var subtitle: String?
    let stopIndex: Int
    let routeIndex: Int
    var layer: StopLayer
    var role: StopRole
    var color: RouteColor
    var lineName: String
    var isTapped = false
    /// The position number(s) shown on the badge, e.g. "3" or "3 · 17".
    var numberLabel: String?
    /// True when this is the first stop of the direction (start glyph).
    var isFirstStop = false
    /// True when this is the last stop of the direction (finish glyph).
    var isLastStop = false

    init(
        coordinate: CLLocationCoordinate2D,
        stopIndex: Int,
        routeIndex: Int,
        title: String?,
        subtitle: String?,
        layer: StopLayer,
        role: StopRole,
        color: RouteColor,
        lineName: String
    ) {
        self.coordinate = coordinate
        self.stopIndex = stopIndex
        self.routeIndex = routeIndex
        self.title = title
        self.subtitle = subtitle
        self.layer = layer
        self.role = role
        self.color = color
        self.lineName = lineName
        super.init()
    }
}

/// A small label placed at the middle of a walk between two ride legs.
final class TransferWalkAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    let id: String
    let minutes: Int
    var title: String? { "Walk \(minutes) min" }

    init(id: String, coordinate: CLLocationCoordinate2D, minutes: Int) {
        self.id = id
        self.coordinate = coordinate
        self.minutes = minutes
        super.init()
    }
}

/// A separate collision-managed text label for a station or important bus
/// stop. Keeping labels out of the circle views lets MapKit hide colliding
/// labels without hiding the station circles themselves.
final class StopLabelAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    let id: String
    var text: String
    var isKey: Bool
    /// Vertical distance from the marker centre to the label centre. Must
    /// clear the badge (28/34/40 pt) so the label's collision rect never
    /// overlaps and suppresses its own badge.
    var offsetY: CGFloat
    var title: String? { text }

    init(
        id: String,
        coordinate: CLLocationCoordinate2D,
        text: String,
        isKey: Bool,
        offsetY: CGFloat = 19
    ) {
        self.id = id
        self.coordinate = coordinate
        self.text = text
        self.isKey = isKey
        self.offsetY = offsetY
        super.init()
    }
}
