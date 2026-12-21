import Foundation
import Observation
import CoreLocation

/// The location-provider surface `LocationTrackingCoordinator` depends on.
/// `LocationProvider` is the production implementation; tests can substitute
/// a fake without touching Core Location.
protocol LocationProviding: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    var onUpdate: ((CLLocation) -> Void)? { get set }
    var onAuthorization: ((CLAuthorizationStatus) -> Void)? { get set }
    var onFailure: ((Error) -> Void)? { get set }
    func start()
    func refreshIdleLocation()
    func setForegroundTracking(_ active: Bool, requestIdleFix: Bool)
    func beginTripTracking()
    func endTripTracking()
}

extension LocationProvider: LocationProviding {}

/// Owns the Core Location provider lifecycle and the battery-sensitive
/// tracking policy: coarse idle fixes, foreground-only route updates,
/// background tracking only while following a trip, the fix timeout and the
/// shared-location widget trigger. Observable location state lives here and
/// is forwarded by `AppModel` so SwiftUI observation keeps working.
@MainActor
@Observable
final class LocationTrackingCoordinator {
    @ObservationIgnored private let provider: LocationProviding
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let recordSharedLocation: (CLLocation) -> Bool

    private(set) var userCoordinate: CLLocationCoordinate2D?
    private(set) var retainedUserCoordinate: CLLocationCoordinate2D?
    var userHorizontalAccuracy: CLLocationDistance?
    var userCourse: CLLocationDirection?
    var locationState: LocationState = .idle
    private(set) var isSceneActive = true
    @ObservationIgnored private(set) var locationRequestedAt: Date?

    @ObservationIgnored var hasRouteContext: () -> Bool = { false }
    @ObservationIgnored var needsWidgetPublish: () -> Bool = { false }
    @ObservationIgnored var onPublishWidget: () -> Void = {}
    @ObservationIgnored var onLocationAccepted: (CLLocation) -> Void = { _ in }

    init(
        provider: LocationProviding = LocationProvider(),
        now: @escaping () -> Date = { Date() },
        recordSharedLocation: @escaping (CLLocation) -> Bool = { SharedLocationStore.record($0) }
    ) {
        self.provider = provider
        self.now = now
        self.recordSharedLocation = recordSharedLocation
        provider.onUpdate = { [weak self] location in
            Task { @MainActor in
                self?.handleUpdate(location)
            }
        }
        provider.onAuthorization = { [weak self] status in
            Task { @MainActor in
                self?.handleAuthorization(status)
            }
        }
        provider.onFailure = { [weak self] _ in
            Task { @MainActor in
                self?.handleFailure()
            }
        }
    }

    func start() {
        locationState = .requesting
        locationRequestedAt = now()
        provider.start()
    }

    func refreshIdleLocation() {
        provider.refreshIdleLocation()
    }

    func setUserCoordinate(_ coordinate: CLLocationCoordinate2D?) {
        // Only plausible coordinates ever reach the map, planner or trip
        // state. Invalid direct/debug assignments clear the live fix instead
        // of letting a bogus point drag the camera or feed MapKit. A valid
        // fix outside the Naples service area is retained (the avatar still
        // shows where the rider is) but the map never centres on it.
        if let coordinate, LocationValidation.isValidCoordinate(coordinate) {
            userCoordinate = coordinate
            retainedUserCoordinate = coordinate
        } else {
            userCoordinate = nil
        }
    }

    func updateTracking() {
        provider.setForegroundTracking(
            isSceneActive && hasRouteContext(),
            requestIdleFix: isSceneActive
        )
    }

    /// Returns true when the active flag actually changed so the model can
    /// refresh or reschedule its clock exactly once.
    @discardableResult
    func setSceneActive(_ active: Bool) -> Bool {
        guard isSceneActive != active else { return false }
        isSceneActive = active
        if active {
            updateTracking()
            provider.refreshIdleLocation()
        } else {
            // Background: never keep foreground-only tracking alive. A
            // followed trip keeps its own background tracking until it ends.
            provider.setForegroundTracking(false, requestIdleFix: false)
        }
        return true
    }

    func beginTripTracking() {
        provider.beginTripTracking()
    }

    func endTripTracking() {
        provider.endTripTracking()
    }

    func updateLocationTimeout() {
        guard locationState == .requesting,
              let requested = locationRequestedAt,
              now().timeIntervalSince(requested) > 12 else { return }
        // Keep "Finding your location…" while the permission dialog is up.
        guard provider.authorizationStatus != .notDetermined else { return }
        locationState = .unavailable
    }

    private func handleUpdate(_ location: CLLocation) {
        // Defense in depth: even a substitute provider cannot push a stale,
        // inaccurate, out-of-area or Null Island fix into the map/UI state.
        guard LocationPolicy.accepts(location, now: now()) else { return }
        setUserCoordinate(location.coordinate)
        userHorizontalAccuracy = location.horizontalAccuracy
        userCourse = UserLocationPresentation.heading(from: location.course)
        locationState = .live
        let movedSignificantly = recordSharedLocation(location)
        if movedSignificantly || needsWidgetPublish() {
            onPublishWidget()
        }
        onLocationAccepted(location)
    }

    private func handleAuthorization(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            if locationState == .denied || locationState == .idle {
                locationState = .requesting
                locationRequestedAt = now()
            }
        case .denied, .restricted:
            locationState = .denied
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }

    private func handleFailure() {
        if userCoordinate == nil {
            locationState = .unavailable
        }
    }
}
