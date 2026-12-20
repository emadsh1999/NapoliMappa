import Testing
import Foundation
@testable import HowToGo

/// Characterization tests for the realtime polling/vehicle matching seam
/// before the vehicle rebuild, journey append, next-arrival and rerank-key
/// logic moves into `RealtimeCoordinator`.
@Suite("Realtime vehicle glue characterization")
@MainActor
struct RealtimeCharacterizationTests {
    @Test("Reranking keeps existing row order and the selected journey identity")
    func rerankPreservesRows() throws {
        let model = AppModel(preview: true)
        let ids = model.transitJourneys.map(\.id)
        let selectedID = try #require(model.selectedJourney?.id)
        #expect(!ids.isEmpty)

        model.rerankTransitJourneys()

        #expect(model.transitJourneys.map(\.id) == ids)
        #expect(model.selectedJourney?.id == selectedID)
    }

    @Test("Without a realtime snapshot no live bus arrival is claimed")
    func noLiveArrivalWithoutSnapshot() throws {
        let model = AppModel(preview: true)
        let journey = try #require(model.selectedJourney)
        let ride = try #require(journey.rideLegs.first)

        #expect(model.liveArrival(forJourney: journey) == nil)
        #expect(model.liveArrival(for: ride) == nil)
    }

    @Test("A move-suggestion rerank still keeps every option and the selected id")
    func rerankMoveTopKeepsOptions() throws {
        let model = AppModel(preview: true)
        let ids = Set(model.transitJourneys.map(\.id))
        let selectedID = try #require(model.selectedJourney?.id)

        model.rerankTransitJourneys(moveSuggestionToTop: true)

        #expect(Set(model.transitJourneys.map(\.id)) == ids)
        #expect(model.selectedJourney?.id == selectedID)
    }

    @Test("Preview model exposes its simulated vehicles, live feed status and next arrival")
    func previewRealtimeState() throws {
        let model = AppModel(preview: true)
        #expect(model.vehicles.map(\.id) == ["preview-1", "preview-2"])
        #expect(model.vehicles.allSatisfy { $0.isRealtime })
        if case .live = model.feedStatus {
            // Expected.
        } else {
            Issue.record("Preview feed status should be live, got \(model.feedStatus)")
        }
        #expect(try #require(model.nextArrivalDate) > Date())
    }

    @Test("Clearing the selection drops vehicles, next arrival and live feed status")
    func clearSelectionResetsRealtimeState() {
        let model = AppModel(preview: true)
        model.clearSelection()
        #expect(model.vehicles.isEmpty)
        #expect(model.nextArrivalDate == nil)
        #expect(model.feedStatus == .none)
        #expect(model.selectedRouteIndex == nil)
    }
}
