import Foundation
import CoreLocation

/// Location tuning values, kept together so the battery contract is testable.
enum LocationPolicy {
    /// Coarse, city-block accuracy while no trip is being followed.
    static let idleAccuracy: CLLocationAccuracy = kCLLocationAccuracyNearestTenMeters
    /// Foreground tracking while a route, directions or place card is open:
    /// fresh enough for the dot and walking distances, too coarse to waste GPS.
    static let foregroundAccuracy: CLLocationAccuracy = kCLLocationAccuracyNearestTenMeters
    static let foregroundDistanceFilter: CLLocationDistance = 12
    /// Only a followed trip asks for precision GPS.
    static let trackingAccuracy: CLLocationAccuracy = kCLLocationAccuracyBest
    static let trackingDistanceFilter: CLLocationDistance = 15
    static let idleDistanceFilter: CLLocationDistance = 25
    static let activityType: CLActivityType = .otherNavigation
    static let maxAcceptedAccuracy: CLLocationAccuracy = 500
    static let maxFixAge: TimeInterval = 90
    static let idlePausesAutomatically = true
    static let foregroundPausesAutomatically = false
    static let trackingPausesAutomatically = false
    static let idleAllowsBackgroundUpdates = false
    static let foregroundAllowsBackgroundUpdates = false
    static let trackingAllowsBackgroundUpdates = true

    /// True when a Core Location fix is fresh, tight enough for the map and a
    /// plausible (non-Null-Island, finite-range) coordinate. Out-of-area
    /// fixes are accepted into location state so the avatar still shows where
    /// the rider is, but the map never centres on them (see
    /// `LocationValidation.isWithinServiceArea`). Rejects stale cached fixes,
    /// negative/wide/NaN accuracy and bogus coordinates such as (0, 0).
    static func accepts(_ location: CLLocation, now: Date = Date()) -> Bool {
        guard LocationValidation.isValidCoordinate(location.coordinate) else { return false }
        let age = location.timestamp.timeIntervalSince(now)
        guard age.isFinite, abs(age) < maxFixAge else { return false }
        let accuracy = location.horizontalAccuracy
        guard accuracy.isFinite, accuracy >= 0, accuracy <= maxAcceptedAccuracy else { return false }
        return true
    }
}

/// One place that maps a location mode to every `CLLocationManager` switch.
/// The provider applies these settings in `configureTripTracking()` and
/// `endTripTracking()`, and tests can assert the real Core Location properties.
enum LocationMode: Equatable {
    case idle
    case foreground
    case trip

    var accuracy: CLLocationAccuracy {
        switch self {
        case .idle: LocationPolicy.idleAccuracy
        case .foreground: LocationPolicy.foregroundAccuracy
        case .trip: LocationPolicy.trackingAccuracy
        }
    }

    var distanceFilter: CLLocationDistance {
        switch self {
        case .idle: LocationPolicy.idleDistanceFilter
        case .foreground: LocationPolicy.foregroundDistanceFilter
        case .trip: LocationPolicy.trackingDistanceFilter
        }
    }

    var pausesAutomatically: Bool {
        switch self {
        case .idle: LocationPolicy.idlePausesAutomatically
        case .foreground: LocationPolicy.foregroundPausesAutomatically
        case .trip: LocationPolicy.trackingPausesAutomatically
        }
    }

    var allowsBackgroundUpdates: Bool {
        switch self {
        case .idle: LocationPolicy.idleAllowsBackgroundUpdates
        case .foreground: LocationPolicy.foregroundAllowsBackgroundUpdates
        case .trip: LocationPolicy.trackingAllowsBackgroundUpdates
        }
    }

    var showsBackgroundIndicator: Bool { self == .trip }
}

/// Thin wrapper so `AppModel` does not have to conform to `CLLocationManagerDelegate`.
///
/// Battery rules:
/// - Idle: one-shot coarse fixes (nearest ten metres, 25 m filter, no
///   continuous updates, no background access, no significant-change monitor).
/// - Foreground route/directions/place card: nearest ten metres, 12 m filter,
///   `.otherNavigation`, no background access, only while the scene is active.
/// - Following a trip: best accuracy, 15 m filter, `.otherNavigation`, and
///   background updates only while the trip is active. The system is not
///   allowed to pause updates during a trip (a vehicle can wait at a stop).
///   Ending the trip returns to foreground tracking if a route is still open,
///   otherwise it stops everything and takes a single coarse fix.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var wantsTripTracking = false
    private var wantsForegroundTracking = false
    private var isContinuous = false
    private var isRequestingIdleFix = false
    /// The last policy applied to the real `CLLocationManager`. Core Location
    /// does not echo `pausesLocationUpdatesAutomatically` back reliably on the
    /// simulator before updates start, so tests read this explicit state.
    private(set) var appliedMode: LocationMode = .idle

    var onUpdate: ((CLLocation) -> Void)?
    var onAuthorization: ((CLAuthorizationStatus) -> Void)?
    var onFailure: ((Error) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = LocationPolicy.activityType
        apply(.idle)
    }

    /// Applies every battery-sensitive switch for one mode to the real
    /// `CLLocationManager`. Kept internal so `LocationPolicy` tests can check
    /// the values `configureTripTracking()` and `endTripTracking()` rely on.
    func apply(_ mode: LocationMode) {
        appliedMode = mode
        manager.desiredAccuracy = mode.accuracy
        manager.distanceFilter = mode.distanceFilter
        manager.activityType = LocationPolicy.activityType
        manager.pausesLocationUpdatesAutomatically = mode.pausesAutomatically
        manager.allowsBackgroundLocationUpdates = mode.allowsBackgroundUpdates
        manager.showsBackgroundLocationIndicator = mode.showsBackgroundIndicator
    }

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            requestIdleLocation()
        case .denied, .restricted:
            onAuthorization?(manager.authorizationStatus)
        @unknown default:
            break
        }
    }

    /// Called when the app returns to the foreground while idle, so the avatar
    /// gets a fresh coarse position without a continuous timer.
    func refreshIdleLocation() {
        guard !wantsTripTracking else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            requestIdleLocation()
        default:
            break
        }
    }

    private func requestIdleLocation() {
        guard !wantsTripTracking, !wantsForegroundTracking, !isContinuous else { return }
        apply(.idle)
        guard !isRequestingIdleFix else { return }
        isRequestingIdleFix = true
        manager.requestLocation()
    }

    /// Foreground-only continuous updates while a route, directions or place
    /// card is on screen. Never requests background access and stops as soon
    /// as the app leaves the foreground or the card closes.
    func setForegroundTracking(_ active: Bool, requestIdleFix: Bool = true) {
        let wasWanted = wantsForegroundTracking
        wantsForegroundTracking = active
        guard !wantsTripTracking else { return }
        if active {
            // `refresh()` calls this on every tick; only start once.
            if wasWanted, isContinuous { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                configureForegroundTracking()
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            default:
                break
            }
            return
        }
        guard wasWanted else { return }
        stopForegroundTracking()
        if requestIdleFix {
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                requestIdleLocation()
            default:
                break
            }
        }
    }

    private func configureForegroundTracking() {
        apply(.foreground)
        isRequestingIdleFix = false
        isContinuous = true
        manager.startUpdatingLocation()
    }

    private func stopForegroundTracking() {
        guard !wantsTripTracking else { return }
        isContinuous = false
        manager.stopUpdatingLocation()
        apply(.idle)
    }

    /// Background and continuous updates are enabled only while a trip is
    /// being followed. At launch the app asks for when-in-use authorization
    /// and never keeps background location on without an active ride.
    func beginTripTracking() {
        wantsTripTracking = true
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            configureTripTracking()
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    private func configureTripTracking() {
        // Waiting at a stop looks stationary to Core Location; automatic pause
        // is off while a rider is following a trip.
        apply(.trip)
        isRequestingIdleFix = false
        isContinuous = true
        manager.startUpdatingLocation()
        // Widget reloads on a material move; this is background location,
        // so only run it while a trip is actively followed.
        if CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        }
    }

    func endTripTracking() {
        wantsTripTracking = false
        isContinuous = false
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopUpdatingLocation()
        // Back to idle: background updates off and automatic pause restored.
        apply(.idle)
        guard manager.authorizationStatus == .authorizedWhenInUse
            || manager.authorizationStatus == .authorizedAlways else { return }
        if wantsForegroundTracking {
            // The route/directions screen is still open in the foreground:
            // drop back to foreground-only updates, never background GPS.
            configureForegroundTracking()
        } else {
            // One fresh coarse fix updates the avatar, then the radio can idle.
            requestIdleLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        isRequestingIdleFix = false
        guard let location = locations.last,
              LocationPolicy.accepts(location, now: Date()) else { return }
        onUpdate?(location)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorization?(manager.authorizationStatus)
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if wantsTripTracking {
                configureTripTracking()
            } else if wantsForegroundTracking {
                configureForegroundTracking()
            } else {
                requestIdleLocation()
            }
        default:
            isRequestingIdleFix = false
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        isRequestingIdleFix = false
        onFailure?(error)
    }
}
