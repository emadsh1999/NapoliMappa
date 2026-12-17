import Foundation
import CoreLocation

/// Location tuning values, kept together so the battery contract is testable.
enum LocationPolicy {
    /// Coarse, city-block accuracy while no trip is being followed.
    static let idleAccuracy: CLLocationAccuracy = kCLLocationAccuracyNearestTenMeters
    /// Only a followed trip asks for precision GPS.
    static let trackingAccuracy: CLLocationAccuracy = kCLLocationAccuracyBest
    static let trackingDistanceFilter: CLLocationDistance = 15
    static let idleDistanceFilter: CLLocationDistance = 25
    static let activityType: CLActivityType = .otherNavigation
    static let maxAcceptedAccuracy: CLLocationAccuracy = 100
    static let maxFixAge: TimeInterval = 90
}

/// Thin wrapper so `AppModel` does not have to conform to `CLLocationManagerDelegate`.
///
/// Battery rules:
/// - Idle: one-shot coarse fixes (nearest ten metres, 25 m filter, no
///   continuous updates, no background access, no significant-change monitor).
/// - Following a trip: best accuracy, 15 m filter, `.otherNavigation`, and
///   background updates only while the trip is active. Ending the trip stops
///   everything and takes a single fresh idle fix.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var wantsTripTracking = false
    private var isContinuous = false
    private var isRequestingIdleFix = false

    var onUpdate: ((CLLocation) -> Void)?
    var onAuthorization: ((CLAuthorizationStatus) -> Void)?
    var onFailure: ((Error) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = LocationPolicy.idleAccuracy
        manager.distanceFilter = LocationPolicy.idleDistanceFilter
        manager.activityType = LocationPolicy.activityType
        manager.pausesLocationUpdatesAutomatically = true
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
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
        guard !wantsTripTracking, !isContinuous else { return }
        manager.desiredAccuracy = LocationPolicy.idleAccuracy
        manager.distanceFilter = LocationPolicy.idleDistanceFilter
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        guard !isRequestingIdleFix else { return }
        isRequestingIdleFix = true
        manager.requestLocation()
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
        manager.desiredAccuracy = LocationPolicy.trackingAccuracy
        manager.distanceFilter = LocationPolicy.trackingDistanceFilter
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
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
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        manager.stopMonitoringSignificantLocationChanges()
        manager.stopUpdatingLocation()
        manager.desiredAccuracy = LocationPolicy.idleAccuracy
        manager.distanceFilter = LocationPolicy.idleDistanceFilter
        // One fresh coarse fix updates the avatar, then the radio can idle.
        if manager.authorizationStatus == .authorizedWhenInUse
            || manager.authorizationStatus == .authorizedAlways {
            requestIdleLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        isRequestingIdleFix = false
        guard let location = locations.last else { return }
        // Ignore stale cached fixes and wildly inaccurate cell fixes.
        guard abs(location.timestamp.timeIntervalSinceNow) < LocationPolicy.maxFixAge,
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= LocationPolicy.maxAcceptedAccuracy else { return }
        onUpdate?(location)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorization?(manager.authorizationStatus)
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if wantsTripTracking {
                configureTripTracking()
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
