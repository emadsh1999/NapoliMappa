import Testing
import Foundation
@testable import HowToGo

@Suite("Trip presentation")
struct TripPresentationTests {
    @Test("Every phase has a title, symbol and walking/waiting flag", arguments: TripPhase.allCases)
    func phaseHasPresentation(_ phase: TripPhase) {
        #expect(!phase.title.isEmpty)
        #expect(!phase.symbol.isEmpty)
        #expect(phase.isWalking == (phase == .walkingToStop || phase == .transferWalk || phase == .finalWalk))
        #expect(phase.isWaiting == (phase == .waitingAtStop))
    }
}

@Suite("Storage keys")
struct StorageKeyTests {
    @Test("Every persisted key is unique")
    func keysAreUnique() {
        let keys = [
            StorageKey.travelHistory,
            StorageKey.decisionLogMigrated,
            StorageKey.personalisationEnabled,
            StorageKey.personalisationResetAt,
            StorageKey.savedPlaces,
            StorageKey.recentSearches,
            StorageKey.lastKnownLocation,
            StorageKey.mapIs3D,
            StorageKey.mapStyle
        ]
        #expect(Set(keys).count == keys.count)
    }

    @Test("Saved-place deep links round-trip an id")
    func savedPlaceLinkRoundTrips() throws {
        let id = UUID().uuidString
        let url = try #require(SavedPlaceLink.url(for: id))
        #expect(SavedPlaceLink.savedPlaceID(from: url) == id)
        let foreign = try #require(URL(string: "https://example.com"))
        #expect(SavedPlaceLink.savedPlaceID(from: foreign) == nil)
    }
}
