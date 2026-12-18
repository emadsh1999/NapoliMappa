import XCTest
import CoreLocation
@testable import HowToGo

final class PersonalisationPolicyTests: XCTestCase {
    private var store: TransitStore!
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
    }

    // MARK: Reasonable set

    func testReasonableSetKeepsFastestAndRejectsLargeRegretLongWalkAndExtraTransfers() {
        let fastest = journey(id: "fast", total: 20, walk: 4, transfers: 0, mode: .bus, route: 0)
        let nearEqual = journey(id: "near", total: 29, walk: 5, transfers: 0, mode: .metro, route: 1)
        let tooSlow = journey(id: "slow", total: 31, walk: 4, transfers: 0, mode: .bus, route: 2)
        let extraTransfer = journey(id: "transfer", total: 25, walk: 4, transfers: 2, mode: .bus, route: 0)
        let longWalk = journey(
            id: "long-walk",
            total: 24,
            walk: 30,
            transfers: 0,
            mode: .bus,
            route: 0,
            firstWalk: 15
        )

        let reasonable = PersonalisationPolicy.reasonableSet(
            [fastest, nearEqual, tooSlow, extraTransfer, longWalk],
            store: store
        )
        XCTAssertEqual(Set(reasonable.map(\.id)), Set(["fast", "near"]))
        XCTAssertTrue(reasonable.contains { $0.id == fastest.id })
    }

    func testFastestIsAlwaysKeptEvenIfItViolatesSoftWalkingLimits() {
        let fastest = journey(
            id: "fast-but-long-walk",
            total: 18,
            walk: 35,
            transfers: 0,
            mode: .bus,
            route: 0,
            firstWalk: 16
        )
        let other = journey(id: "other", total: 28, walk: 5, transfers: 0, mode: .bus, route: 1)
        let reasonable = PersonalisationPolicy.reasonableSet([fastest, other], store: store)
        XCTAssertTrue(reasonable.contains { $0.id == fastest.id })
    }

    // MARK: Habit correction

    func testBusLoverWithMetroClearlyBetterGetsMetroFirst() {
        let bus = journey(id: "bus", total: 29, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 20, walk: 4, transfers: 0, mode: .metro, route: 2)
        let decisions = busHistory(count: 6, origin: context(metroNearby: true).originCell)

        let suggestion = PersonalisationPolicy.suggest(
            [bus, metro],
            scores: [bus.id: 0.95, metro.id: 0.10],
            context: context(metroNearby: true),
            decisions: decisions,
            enabled: true
        )

        XCTAssertEqual(suggestion?.ordered.first?.id, metro.id)
        XCTAssertEqual(suggestion?.suggestedID, metro.id)
        XCTAssertEqual(
            suggestion?.ordered.map(\.id),
            [metro.id, bus.id],
            "the clearly faster option leads and the habitual bus stays in the list"
        )
        XCTAssertFalse(suggestion?.isExploration ?? true)
    }

    func testBusLoverWithNoMetroNearbyStillGetsBusFirst() {
        let bus = journey(id: "bus", total: 24, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 22, walk: 4, transfers: 0, mode: .metro, route: 2)
        let decisions = busHistory(count: 6, origin: context(metroNearby: false).originCell)

        let suggestion = PersonalisationPolicy.suggest(
            [bus, metro],
            scores: [bus.id: 0.90, metro.id: 0.20],
            context: context(metroNearby: false),
            decisions: decisions,
            enabled: true
        )

        XCTAssertEqual(suggestion?.ordered.first?.id, bus.id)
        XCTAssertEqual(suggestion?.suggestedID, bus.id)
    }

    func testHabitNeverPromotesAFifteenMinuteSlowerOption() {
        let bus = journey(id: "bus", total: 40, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 25, walk: 4, transfers: 0, mode: .metro, route: 2)
        let decisions = busHistory(count: 8, origin: context(metroNearby: true).originCell)

        let reasonable = PersonalisationPolicy.reasonableSet([bus, metro], store: store)
        XCTAssertFalse(reasonable.contains { $0.id == bus.id }, "15 minutes slower is not reasonable")

        let suggestion = PersonalisationPolicy.suggest(
            reasonable,
            scores: [bus.id: 0.99, metro.id: 0.01],
            context: context(metroNearby: true),
            decisions: decisions,
            enabled: true
        )
        XCTAssertEqual(suggestion?.ordered.first?.id, metro.id)
    }

    func testColdStartKeepsFastestFirstEvenWhenAffinityLikeScoreIsLower() {
        let bus = journey(id: "bus", total: 30, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 24, walk: 4, transfers: 0, mode: .metro, route: 2)

        let suggestion = PersonalisationPolicy.suggest(
            [bus, metro],
            scores: [bus.id: 0.95, metro.id: 0.10],
            context: context(metroNearby: true),
            decisions: [],
            enabled: true
        )
        XCTAssertEqual(suggestion?.ordered.first?.id, metro.id)
    }

    func testExplorationAfterHabitStreakOnlyWhenAlternativesAreClose() {
        let bus = journey(id: "bus", total: 20, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 22, walk: 4, transfers: 0, mode: .metro, route: 2)
        let decisions = busHistory(count: 10, origin: context(metroNearby: true).originCell)

        let suggestion = PersonalisationPolicy.suggest(
            [bus, metro],
            scores: [bus.id: 0.95, metro.id: 0.10],
            context: context(metroNearby: true),
            decisions: decisions,
            enabled: true
        )
        XCTAssertEqual(suggestion?.suggestedID, metro.id)
        XCTAssertTrue(suggestion?.isExploration ?? false)
        XCTAssertEqual(PersonalisationPolicy.habitStreak(decisions, mode: "bus"), 10)
    }

    func testExplorationDoesNotPromoteAnOptionOutsideThreeMinutes() {
        let bus = journey(id: "bus", total: 20, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 25, walk: 4, transfers: 0, mode: .metro, route: 2)
        let decisions = busHistory(count: 10, origin: context(metroNearby: true).originCell)

        let suggestion = PersonalisationPolicy.suggest(
            [bus, metro],
            scores: [bus.id: 0.95, metro.id: 0.10],
            context: context(metroNearby: true),
            decisions: decisions,
            enabled: true
        )
        XCTAssertEqual(suggestion?.suggestedID, bus.id)
        XCTAssertFalse(suggestion?.isExploration ?? true)
    }

    func testPersonalisationOffUsesFastestFirst() {
        let bus = journey(id: "bus", total: 30, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 24, walk: 4, transfers: 0, mode: .metro, route: 2)
        let decisions = busHistory(count: 10, origin: context(metroNearby: true).originCell)

        let suggestion = PersonalisationPolicy.suggest(
            [bus, metro],
            scores: [bus.id: 0.99, metro.id: 0.01],
            context: context(metroNearby: true),
            decisions: decisions,
            enabled: false
        )
        XCTAssertEqual(suggestion?.suggestedID, metro.id)
        XCTAssertFalse(suggestion?.isExploration ?? true)
    }

    // MARK: Explanation

    func testReasonUsesTheLargestContributingFeature() {
        let bus = journey(id: "bus", total: 20, walk: 5, transfers: 0, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 22, walk: 4, transfers: 0, mode: .metro, route: 2)
        let context = context(metroNearby: true)
        let busFeatures = JourneyFeatures.make(
            for: bus, in: [bus, metro], context: context, store: store
        )
        let metroFeatures = JourneyFeatures.make(
            for: metro, in: [bus, metro], context: context, store: store
        )

        var metroWeight = [Double](repeating: 0, count: JourneyFeatures.names.count)
        metroWeight[22] = 1.0
        XCTAssertEqual(
            PersonalisationPolicy.reason(
                suggested: metro,
                suggestedFeatures: metroFeatures,
                fastest: bus,
                fastestFeatures: busFeatures,
                weights: metroWeight
            ),
            "Metro is faster from here"
        )

        var walkWeight = [Double](repeating: 0, count: JourneyFeatures.names.count)
        walkWeight[16] = -1.0
        XCTAssertEqual(
            PersonalisationPolicy.reason(
                suggested: metro,
                suggestedFeatures: metroFeatures,
                fastest: bus,
                fastestFeatures: busFeatures,
                weights: walkWeight
            ),
            "Shorter walk"
        )

        var affinityWeight = [Double](repeating: 0, count: JourneyFeatures.names.count)
        affinityWeight[29] = 1.0
        XCTAssertEqual(
            PersonalisationPolicy.reason(
                suggested: metro,
                suggestedFeatures: metroFeatures,
                fastest: bus,
                fastestFeatures: busFeatures,
                weights: affinityWeight
            ),
            "Almost as fast",
            "zero affinity in both options must not invent a habit reason"
        )
    }

    func testFastestSuggestionIsLabelledFastest() {
        let bus = journey(id: "bus", total: 20, walk: 5, transfers: 0, mode: .bus, route: 0)
        let context = context(metroNearby: true)
        let features = JourneyFeatures.make(
            for: bus, in: [bus], context: context, store: store
        )
        XCTAssertEqual(
            PersonalisationPolicy.reason(
                suggested: bus,
                suggestedFeatures: features,
                fastest: bus,
                fastestFeatures: features,
                weights: PreferenceScorer.priorWeights
            ),
            "Fastest"
        )
    }

    // MARK: Helpers

    private func context(metroNearby: Bool) -> JourneyContext {
        JourneyContext(
            now: base,
            originCell: JourneyCell(latitude: 40.842, longitude: 14.252),
            destinationCell: JourneyCell(latitude: 40.860, longitude: 14.270),
            distanceMeters: 4_200,
            nearestStopMeters: [
                "bus": 80,
                "metro": metroNearby ? 120 : 2_800,
            ],
            walkingMinutesToFirstStop: 4,
            availableModes: metroNearby ? ["bus", "metro"] : ["bus"],
            isFrequentOrigin: true,
            isSavedDestination: true
        )
    }

    private func busHistory(count: Int, origin: JourneyCell) -> [JourneyDecision] {
        let destination = context(metroNearby: true).destinationCell
        let option = JourneyOptionSnapshot(
            id: "bus-option",
            totalMinutes: 24,
            waitMinutes: 5,
            rideMinutes: 14,
            walkMinutes: 5,
            transfers: 0,
            modes: ["bus"],
            lines: ["R1"],
            firstLegMode: "bus",
            departure: base
        )
        return (0..<count).map { index in
            JourneyDecision(
                date: base.addingTimeInterval(TimeInterval(index * 60)),
                origin: origin,
                destination: destination,
                options: [option],
                chosenOptionID: option.id,
                systemFirstOptionID: option.id,
                suggestedOptionID: option.id,
                wasOverride: false,
                wasExploration: false,
                source: .selected
            )
        }
    }

    private func journey(
        id: String,
        total: Int,
        walk: Int,
        transfers: Int,
        mode: TransitMode,
        route: Int,
        firstWalk: Int? = nil
    ) -> TransitJourney {
        let ride = TransitJourneyLeg.ride(
            id: "\(id)-ride",
            routeIndex: route,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 5,
            departure: base.addingTimeInterval(300),
            arrival: base.addingTimeInterval(TimeInterval(total * 60)),
            minutes: total - (firstWalk ?? max(1, walk / 2)) - 5,
            stopCount: 5,
            routeShortName: "R\(route + 1)",
            headsign: "Destinazione",
            mode: mode,
            coordinates: [store.stops[1].coordinate, store.stops[5].coordinate]
        )
        let walkLeg = TransitJourneyLeg.walk(
            id: "\(id)-walk",
            from: store.stops[0].coordinate,
            to: store.stops[1].coordinate,
            minutes: firstWalk ?? max(1, walk / 2),
            title: "Walk"
        )
        return TransitJourney(
            id: id,
            legs: [walkLeg, ride],
            departure: base,
            arrival: base.addingTimeInterval(TimeInterval(total * 60)),
            totalMinutes: total,
            walkMinutes: walk,
            waitMinutes: 5,
            transferCount: transfers,
            transfers: []
        )
    }
}
