import Foundation
import CoreLocation
import WidgetKit

/// Owns the shared widget payload write and the WidgetKit timeline reloads.
/// `AppModel` supplies the current state; identical visible content is
/// suppressed unless launch/reset asks for a forced publish.
@MainActor
final class WidgetPublishingCoordinator {
    private let savePayload: (WidgetPayload) -> Void
    private let reloadAllTimelines: () -> Void
    private(set) var lastPublishedPayload: WidgetPayload?

    init(
        savePayload: @escaping (WidgetPayload) -> Void = { WidgetPayloadStore.save($0) },
        reloadAllTimelines: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        self.savePayload = savePayload
        self.reloadAllTimelines = reloadAllTimelines
    }

    /// True when no payload has been published yet or the last one had no
    /// shared location, so the next accepted fix must publish immediately.
    var needsLocationPublish: Bool {
        lastPublishedPayload == nil || lastPublishedPayload?.lastKnownLocation == nil
    }

    /// Builds the shared widget payload from the model's current state. Pure
    /// inputs let tests cover the mapping without a running app.
    func makePayload(
        at current: Date,
        userCoordinate: CLLocationCoordinate2D?,
        savedPlaces: [SavedPlace],
        store: TransitStore,
        isRiding: Bool,
        journey: TransitJourney?,
        tripProgress: TripProgress?,
        navigation: TripNavigationInstruction?,
        destinationName: String,
        tripNavigator: TripNavigator?
    ) -> WidgetPayload {
        let lastKnown = SharedLocationStore.lastKnown()
            ?? userCoordinate.map {
                SharedLocation(latitude: $0.latitude, longitude: $0.longitude, updatedAt: current)
            }
        let trip = WidgetPayloadPublisher.makeCurrentTrip(
            isRiding: isRiding,
            journey: journey,
            rideIndex: tripProgress?.rideIndex ?? 0,
            navigation: navigation,
            destinationName: destinationName,
            store: store,
            stopsRemaining: tripNavigator?.stopsRemaining,
            now: current
        )
        return WidgetPayloadPublisher.makePayload(
            savedPlaces: savedPlaces,
            lastKnown: lastKnown,
            store: store,
            now: current,
            currentTrip: trip
        )
    }

    /// Writes the payload to the App Group and reloads every widget timeline
    /// only when the visible content changed (or on launch/reset via `force`).
    @discardableResult
    func publish(_ payload: WidgetPayload, force: Bool = false) -> Bool {
        if !force,
           let lastPublishedPayload,
           lastPublishedPayload.hasSameContent(as: payload) {
            return false
        }
        savePayload(payload)
        reloadAllTimelines()
        lastPublishedPayload = payload
        AppLog.widget.debug(
            "Widget payload published: places=\(payload.savedPlaces.count, privacy: .public) departures=\(payload.nextDepartures.count, privacy: .public) trip=\(payload.currentTrip != nil, privacy: .public)"
        )
        return true
    }
}
