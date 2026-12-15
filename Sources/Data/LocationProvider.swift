import Foundation
import CoreLocation

/// Thin wrapper so `AppModel` does not have to conform to `CLLocationManagerDelegate`.
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var wantsTripTracking = false

    var onUpdate: ((CLLocation) -> Void)?
    var onAuthorization: ((CLAuthorizationStatus) -> Void)?
    var onFailure: ((Error) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
    }

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }

    func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            startUpdates()
        case .denied, .restricted:
            onAuthorization?(manager.authorizationStatus)
        @unknown default:
            break
        }
    }

    private func startUpdates() {
        // Foreground updates only. Background capability is switched on in
        // `beginTripTracking` and off again as soon as the trip ends.
        manager.startUpdatingLocation()
    }

    /// Background updates are enabled only while a trip is being followed.
    /// At launch the app asks for when-in-use authorization and never keeps a
    /// background indicator on without an active ride.
    func beginTripTracking() {
        wantsTripTracking = true
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            startUpdates()
            // Widget reloads on a material move; this is background location,
            // so only run it while a trip is actively followed.
            if CLLocationManager.significantLocationChangeMonitoringAvailable() {
                manager.startMonitoringSignificantLocationChanges()
            }
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            break
        @unknown default:
            break
        }
    }

    func endTripTracking() {
        wantsTripTracking = false
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        manager.stopMonitoringSignificantLocationChanges()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        // Ignore stale cached fixes (e.g. from a previous trip) so the
        // avatar snaps to a fresh position.
        guard abs(location.timestamp.timeIntervalSinceNow) < 90 else { return }
        onUpdate?(location)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorization?(manager.authorizationStatus)
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            startUpdates()
            if wantsTripTracking { beginTripTracking() }
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onFailure?(error)
    }
}
