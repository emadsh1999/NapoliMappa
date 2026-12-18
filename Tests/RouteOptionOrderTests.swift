import XCTest
import CoreLocation
@testable import HowToGo

final class RouteOptionOrderTests: XCTestCase {
    private var store: TransitStore!
    private let base = Date(timeIntervalSince1970: 1_797_240_000)
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        store = try TransitStore(contentsOf: url)
        suiteName = "RouteOptionOrderTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RouteOptionOrderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Stable row order

    func testRerankKeepsEveryRowInPlaceAndRefreshesChangedValues() {
        let bus = journey(id: "bus", total: 20, walk: 4, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 24, walk: 5, mode: .metro, route: 1)
        let tram = journey(id: "tram", total: 29, walk: 4, mode: .tram, route: 2)
        let previous = [bus, metro, tram]

        // A live rerank may order and price the same options differently.
        let reranked = [
            tram.ranking(score: 0.91, isFastest: false, isRecommended: true),
            metro.shifted(by: 180).ranking(score: 0.70, isFastest: false, isRecommended: false),
            bus.shifted(by: 120).ranking(score: 0.55, isFastest: false, isRecommended: false),
        ]

        let merged = RouteOptionOrder.merge(previous: previous, reranked: reranked)

        XCTAssertEqual(merged.map(\.id), ["bus", "metro", "tram"], "every row keeps its existing position")
        XCTAssertEqual(merged.map(\.totalMinutes), [22, 27, 29], "existing rows receive the refreshed values")
        XCTAssertEqual(merged.first?.score, 0.55)
        XCTAssertEqual(merged.count, 3)
    }

    func testMergeNeverDropsAnOldOptionAndAppendsNewOnes() {
        let bus = journey(id: "bus", total: 20, walk: 4, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 24, walk: 5, mode: .metro, route: 1)
        let tram = journey(id: "tram", total: 29, walk: 4, mode: .tram, route: 2)
        let ferry = journey(id: "ferry", total: 35, walk: 6, mode: .ferry, route: 2)

        let merged = RouteOptionOrder.merge(
            previous: [bus, metro],
            reranked: [ferry, tram, bus]
        )

        XCTAssertEqual(
            merged.map(\.id),
            ["bus", "metro", "ferry", "tram"],
            "an old option missing from the rerank is kept rather than deleted"
        )
    }

    func testMoveSuggestionToTopMovesOnlyTheTopOption() {
        let bus = journey(id: "bus", total: 20, walk: 4, mode: .bus, route: 0)
        let metro = journey(id: "metro", total: 24, walk: 5, mode: .metro, route: 1)
        let tram = journey(id: "tram", total: 29, walk: 4, mode: .tram, route: 2)

        let merged = RouteOptionOrder.merge(
            previous: [bus, metro, tram],
            reranked: [tram, bus, metro],
            moveSuggestionToTop: true
        )

        XCTAssertEqual(merged.map(\.id), ["tram", "bus", "metro"])
    }

    func testSuggestedBadgeOnlyAppliesToTheFirstRow() {
        let bus = journey(id: "bus", total: 20, walk: 4, mode: .bus, route: 0)
            .ranking(score: 0.2, isFastest: true, isRecommended: true)
        let metro = journey(id: "metro", total: 24, walk: 5, mode: .metro, route: 1)
            .ranking(score: 0.8, isFastest: false, isRecommended: true)

        XCTAssertTrue(RouteOptionOrder.isShownAsSuggested(bus, in: [bus, metro]))
        XCTAssertFalse(RouteOptionOrder.isShownAsSuggested(metro, in: [bus, metro]))
    }

    // MARK: - Learning never filters options

    func testManyRecordedChoicesNeverDropAnOption() throws {
        let context = JourneyContext(
            now: base,
            originCell: JourneyCell(latitude: 40.842, longitude: 14.252),
            destinationCell: JourneyCell(latitude: 40.860, longitude: 14.270),
            distanceMeters: 4_200,
            nearestStopMeters: ["bus": 80, "metro": 120],
            walkingMinutesToFirstStop: 4,
            availableModes: ["bus", "metro", "tram"],
            isFrequentOrigin: true,
            isSavedDestination: true
        )
        let journeys = [
            journey(id: "bus", total: 20, walk: 4, mode: .bus, route: 0),
            journey(id: "metro", total: 22, walk: 4, mode: .metro, route: 1),
            journey(id: "tram", total: 25, walk: 5, mode: .tram, route: 2),
            journey(id: "bus-2", total: 28, walk: 4, mode: .bus, route: 0),
        ]
        let log = DecisionLog(
            fileURL: directory.appendingPathComponent("decisions.json"),
            defaults: defaults
        )
        log.isEnabled = true

        let options = journeys.map { option(for: $0, in: journeys, context: context) }
        for index in 0..<60 {
            let chosen = index % 2 == 0 ? "bus" : "metro"
            let recorded = log.record(
                date: base.addingTimeInterval(TimeInterval(index * 60)),
                origin: context.originCell,
                destination: context.destinationCell,
                options: options,
                chosenOptionID: chosen,
                systemFirstOptionID: "bus",
                source: .selected
            )
            XCTAssertNotNil(recorded)
        }
        XCTAssertEqual(log.count, 60)

        let ranked = TransitJourneyPlanner.rank(
            journeys,
            store: store,
            context: context,
            decisions: log,
            scorer: PreferenceScorer()
        )

        XCTAssertEqual(ranked.count, journeys.count, "learning must never filter an option out")
        XCTAssertEqual(Set(ranked.map(\.id)), Set(journeys.map(\.id)))
        XCTAssertEqual(ranked.filter(\.isRecommended).count, 1)
        XCTAssertEqual(ranked.filter(\.isFastest).count, 1)
    }

    // MARK: - Helpers

    private func option(
        for journey: TransitJourney,
        in journeys: [TransitJourney],
        context: JourneyContext
    ) -> JourneyOptionSnapshot {
        let rides = journey.rideLegs
        let features = JourneyFeatures.make(
            for: journey,
            in: journeys,
            context: context,
            store: store
        )
        return JourneyOptionSnapshot(
            id: journey.id,
            totalMinutes: journey.totalMinutes,
            waitMinutes: journey.waitMinutes,
            rideMinutes: rides.reduce(0) { $0 + $1.minutes },
            walkMinutes: journey.walkMinutes,
            transfers: journey.transferCount,
            modes: rides.compactMap { $0.mode?.rawValue },
            lines: rides.compactMap(\.routeShortName),
            firstLegMode: rides.first?.mode?.rawValue,
            departure: journey.departure,
            walkToFirstStopMinutes: journey.legs.first(where: { $0.kind == .walk })?.minutes,
            featureVector: features.vector
        )
    }

    private func journey(
        id: String,
        total: Int,
        walk: Int,
        mode: TransitMode,
        route: Int
    ) -> TransitJourney {
        let ride = TransitJourneyLeg.ride(
            id: "\(id)-ride",
            routeIndex: route,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 5,
            departure: base.addingTimeInterval(300),
            arrival: base.addingTimeInterval(TimeInterval(total * 60)),
            minutes: total - max(1, walk / 2) - 5,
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
            minutes: max(1, walk / 2),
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
            transferCount: 0,
            transfers: []
        )
    }
}
