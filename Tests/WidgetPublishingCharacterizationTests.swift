import Testing
import Foundation
import CoreLocation
@testable import HowToGo

/// Characterization tests for the widget publishing seam. They pin the
/// existing `AppModel.publishWidgetPayload` contract before the code moves
/// into `WidgetPublishingCoordinator`: forced publishes always write and
/// reload, identical content is suppressed, a visible state change publishes
/// again, and the stored payload carries the current places and location.
@Suite("Widget publishing characterization")
@MainActor
struct WidgetPublishingCharacterizationTests {
    private func makeTempDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "WidgetPublishingCharacterizationTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test("Publishing writes the payload, suppresses identical content and publishes on change or force")
    func publishForceSuppressionAndChange() throws {
        let appGroup = try #require(UserDefaults(suiteName: StorageGroup.appGroupID))
        let savedPayload = appGroup.data(forKey: StorageKey.widgetPayload)
        let savedLocation = appGroup.data(forKey: StorageKey.lastKnownLocation)
        defer {
            if let savedPayload {
                appGroup.set(savedPayload, forKey: StorageKey.widgetPayload)
            } else {
                appGroup.removeObject(forKey: StorageKey.widgetPayload)
            }
            if let savedLocation {
                appGroup.set(savedLocation, forKey: StorageKey.lastKnownLocation)
            } else {
                appGroup.removeObject(forKey: StorageKey.lastKnownLocation)
            }
        }
        appGroup.removeObject(forKey: StorageKey.widgetPayload)
        appGroup.removeObject(forKey: StorageKey.lastKnownLocation)
        let recordedLocation = CLLocation(latitude: 40.8437, longitude: 14.2527)
        SharedLocationStore.record(recordedLocation, defaults: appGroup)

        let (defaults, suite) = try makeTempDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TransitStore.shared
        let controller = SavedPlacesController(
            store: SavedPlacesStore(defaults: defaults)
        )
        let viewModel = SavedPlacesViewModel(store: store, controller: controller)
        let model = AppModel(preview: true, savedPlacesModel: viewModel)

        let first = model.publishWidgetPayload(force: true)
        #expect(first)

        let stored = try #require(WidgetPayloadStore.load(from: appGroup))
        #expect(stored.savedPlaces.isEmpty)
        #expect(stored.version == WidgetPayload.currentVersion)
        let lastKnown = try #require(stored.lastKnownLocation)
        #expect(abs(lastKnown.latitude - 40.8437) < 0.000_001)
        #expect(abs(lastKnown.longitude - 14.2527) < 0.000_001)
        #expect(model.userCoordinate != nil)
        #expect(stored.currentTrip == nil)

        // Same content: no second write/reload.
        #expect(!model.publishWidgetPayload())
        // Forced publish bypasses suppression.
        #expect(model.publishWidgetPayload(force: true))

        // A saved place change publishes through the view model callback.
        let stop = try #require(store.stops.first)
        viewModel.beginNaming(.stop(stop, index: 0))
        viewModel.commitPendingName(entered: "Dante")
        #expect(viewModel.places.count == 1)
        let afterChange = try #require(WidgetPayloadStore.load(from: appGroup))
        #expect(afterChange.savedPlaces.map(\.name) == ["Dante"])
        // The callback already published the new content.
        #expect(!model.publishWidgetPayload())
    }

    @Test("Last known shared location is used in the payload when present")
    func lastKnownLocationPreferred() throws {
        let appGroup = try #require(UserDefaults(suiteName: StorageGroup.appGroupID))
        let savedPayload = appGroup.data(forKey: StorageKey.widgetPayload)
        let savedLocation = appGroup.data(forKey: StorageKey.lastKnownLocation)
        defer {
            if let savedPayload {
                appGroup.set(savedPayload, forKey: StorageKey.widgetPayload)
            } else {
                appGroup.removeObject(forKey: StorageKey.widgetPayload)
            }
            if let savedLocation {
                appGroup.set(savedLocation, forKey: StorageKey.lastKnownLocation)
            } else {
                appGroup.removeObject(forKey: StorageKey.lastKnownLocation)
            }
        }
        let location = CLLocation(
            latitude: 40.85,
            longitude: 14.26
        )
        SharedLocationStore.record(location, defaults: appGroup)

        let (defaults, suite) = try makeTempDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TransitStore.shared
        let viewModel = SavedPlacesViewModel(
            store: store,
            controller: SavedPlacesController(store: SavedPlacesStore(defaults: defaults))
        )
        let model = AppModel(preview: true, savedPlacesModel: viewModel)
        #expect(model.publishWidgetPayload(force: true))

        let stored = try #require(WidgetPayloadStore.load(from: appGroup))
        let lastKnown = try #require(stored.lastKnownLocation)
        #expect(abs(lastKnown.latitude - 40.85) < 0.000_001)
        #expect(abs(lastKnown.longitude - 14.26) < 0.000_001)
    }

    @Test("Coordinator saves and reloads only when visible content changes or force is set")
    func coordinatorSuppression() {
        var saved: [WidgetPayload] = []
        var reloads = 0
        let coordinator = WidgetPublishingCoordinator(
            savePayload: { saved.append($0) },
            reloadAllTimelines: { reloads += 1 }
        )
        let first = WidgetPayload(
            generatedAt: Date(timeIntervalSince1970: 1_000),
            savedPlaces: [],
            lastKnownLocation: SharedLocation(
                latitude: 40.84,
                longitude: 14.25,
                updatedAt: Date(timeIntervalSince1970: 1_000)
            )
        )
        #expect(coordinator.needsLocationPublish)
        #expect(coordinator.publish(first))
        #expect(!coordinator.needsLocationPublish)
        #expect(saved.count == 1)
        #expect(reloads == 1)

        // A new timestamp with identical visible content is suppressed.
        var timestampOnly = first
        timestampOnly.generatedAt = Date(timeIntervalSince1970: 2_000)
        #expect(!coordinator.publish(timestampOnly))
        #expect(saved.count == 1)
        #expect(reloads == 1)

        #expect(coordinator.publish(timestampOnly, force: true))
        #expect(saved.count == 2)
        #expect(reloads == 2)

        var changed = first
        changed.savedPlaces = [
            SavedPlace(name: "Home", latitude: 40.84, longitude: 14.25)
        ]
        #expect(coordinator.publish(changed))
        #expect(saved.count == 3)
        #expect(reloads == 3)
    }
}
