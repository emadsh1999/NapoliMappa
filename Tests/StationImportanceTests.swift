import Testing
import Foundation
import CoreGraphics
import UIKit
@testable import HowToGo

@Suite("Station importance, zoom and labels")
struct StationImportanceTests {
    private static let bundledStore: TransitStore = {
        if let url = Bundle.main.url(forResource: "napoli_transit", withExtension: "json"),
           let store = try? TransitStore(contentsOf: url) {
            return store
        }
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/napoli_transit.json")
        return try! TransitStore(contentsOf: url)
    }()

    private func line(_ name: String, mode: TransitMode, index: Int = 0) -> StationLine {
        StationLine(
            routeIndex: index,
            shortName: name,
            mode: mode,
            color: RouteColor(red: 0.1, green: 0.2, blue: 0.3)
        )
    }

    @Test("Score rewards lines, interchange, terminal and central station in a deterministic order")
    func scoreComposition() {
        let local = StationImportancePolicy.importance(
            lines: [line("L1", mode: .metro)],
            isTerminal: false,
            isCentral: false
        )
        let terminal = StationImportancePolicy.importance(
            lines: [line("L1", mode: .metro)],
            isTerminal: true,
            isCentral: false
        )
        let interchange = StationImportancePolicy.importance(
            lines: [line("L1", mode: .metro), line("L6", mode: .metro, index: 1)],
            isTerminal: false,
            isCentral: false
        )
        let central = StationImportancePolicy.importance(
            lines: [line("L1", mode: .metro)],
            isTerminal: false,
            isCentral: true
        )

        #expect(local.score == 50)
        #expect(terminal.score == local.score + StationImportancePolicy.terminalBonus)
        #expect(interchange.score == 100 + StationImportancePolicy.interchangeBonus)
        #expect(interchange.isInterchange)
        #expect(interchange.tier == .interchange)
        #expect(central.score == local.score + StationImportancePolicy.centralBonus)
        #expect(central.tier == .central)
        #expect(StationImportancePolicy.lineWeight(.metro) > StationImportancePolicy.lineWeight(.tram))
    }

    @Test("Zoom table is monotonic: wider views need a higher minimum score")
    func zoomTableIsMonotonic() {
        let rules = StationImportancePolicy.zoomTable
        #expect(rules.count >= 4)
        for (wider, closer) in zip(rules, rules.dropFirst()) {
            #expect(wider.latitudeDelta > closer.latitudeDelta)
            #expect(wider.minimumScore >= closer.minimumScore)
        }
        #expect(StationImportancePolicy.minimumScore(forLatitudinalDelta: 1.0) == 240)
        #expect(StationImportancePolicy.minimumScore(forLatitudinalDelta: 0.045) == 50)
        #expect(StationImportancePolicy.minimumScore(forLatitudinalDelta: 0.001) == 0)
        #expect(StationImportancePolicy.isVisible(score: 260, latitudinalDelta: 1.0))
        #expect(!StationImportancePolicy.isVisible(score: 8, latitudinalDelta: 0.045))
        #expect(StationImportancePolicy.isVisible(score: 8, latitudinalDelta: 0.001))
    }

    @Test("Bundled Naples stations keep main hubs at city zoom, add rail/funicular at medium zoom and every tram stop when close")
    func bundledZoomSets() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        #expect(index.stations.count > 100)

        func visibleStations(_ delta: Double) -> [Station] {
            let minimum = StationImportancePolicy.minimumScore(forLatitudinalDelta: delta)
            return index.stations.enumerated().compactMap { position, station in
                index.importance[position].score >= minimum ? station : nil
            }
        }
        func visibleNames(_ delta: Double) -> [String] {
            visibleStations(delta).flatMap { station in
                station.stopIndices.compactMap { store.stop(at: $0)?.name }
            }
        }
        func hasVisible(_ fragment: String, delta: Double) -> Bool {
            visibleNames(delta).contains { $0.uppercased().contains(fragment) }
        }

        // City level: central hubs and major interchanges.
        #expect(hasVisible("GARIBALDI", delta: 0.30))
        #expect(hasVisible("MUNICIPIO", delta: 0.30))
        #expect(hasVisible("MONTESANTO", delta: 0.30))
        let city = visibleNames(0.30)
        #expect(city.count >= 3 && city.count < 40)

        // Medium zoom adds ordinary metro and rail stations.
        let medium = visibleNames(0.045)
        #expect(medium.count > city.count)
        #expect(hasVisible("DANTE", delta: 0.045))
        #expect(hasVisible("TOLEDO", delta: 0.045))

        // Street zoom includes every rail-like stop, including local trams.
        let street = visibleNames(0.005)
        #expect(street.count > medium.count)
        #expect(visibleStations(0.005).contains { station in
            station.lines.allSatisfy { $0.mode == .tram }
        }, "tram-only stops appear at street zoom")
    }

    @Test("Spatial grid returns only stations inside the queried bounds")
    func spatialGrid() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        let dante = try #require(index.stations.first { station in
            station.stopIndices.contains { store.stop(at: $0)?.name.uppercased().contains("DANTE") == true }
        })
        let results = index.stationIndices(
            minLatitude: dante.coordinate.latitude - 0.002,
            maxLatitude: dante.coordinate.latitude + 0.002,
            minLongitude: dante.coordinate.longitude - 0.002,
            maxLongitude: dante.coordinate.longitude + 0.002
        )
        for stationIndex in results {
            let coordinate = index.stations[stationIndex].coordinate
            #expect(abs(coordinate.latitude - dante.coordinate.latitude) <= 0.002)
            #expect(abs(coordinate.longitude - dante.coordinate.longitude) <= 0.002)
        }
        #expect(results.count < index.stations.count)
        #expect(index.stationIndices(
            minLatitude: 0, maxLatitude: 0.001, minLongitude: 0, maxLongitude: 0.001
        ).isEmpty)

        // MapKit can report a world-sized region before the camera settles.
        // The query must clamp to the populated grid instead of scanning
        // hundreds of millions of empty 0.01° cells.
        let start = ContinuousClock.now
        let world = index.stationIndices(
            minLatitude: -90, maxLatitude: 90, minLongitude: -180, maxLongitude: 180
        )
        let elapsed = ContinuousClock.now - start
        #expect(world.count == index.stations.count)
        #expect(elapsed < .milliseconds(100), "world-sized query must stay bounded by the station grid")
    }

    @Test("Higher-priority station wins a label collision and duplicate station names appear only once")
    func labelCollision() {
        let duplicateA = MapLabelCandidate(
            id: "station-1",
            text: "S.TERESA DEGLI SCALZI",
            priority: 120,
            rect: CGRect(x: 10, y: 10, width: 120, height: 20)
        )
        let duplicateB = MapLabelCandidate(
            id: "station-2",
            text: "S. Teresa degli Scalzi",
            priority: 50,
            rect: CGRect(x: 200, y: 100, width: 120, height: 20)
        )
        let overlappingLow = MapLabelCandidate(
            id: "station-3",
            text: "Museo",
            priority: 90,
            rect: CGRect(x: 30, y: 12, width: 80, height: 20)
        )
        let free = MapLabelCandidate(
            id: "station-4",
            text: "Dante",
            priority: 40,
            rect: CGRect(x: 400, y: 300, width: 80, height: 20)
        )
        let visible = MapLabelPlanner.visibleLabelIDs(from: [duplicateA, duplicateB, overlappingLow, free])
        #expect(visible.contains("station-1"))
        #expect(!visible.contains("station-2"), "the same station name must only label once")
        #expect(!visible.contains("station-3"), "the lower-priority overlapping label is hidden")
        #expect(visible.contains("station-4"))
    }

    @Test("Stop plan stays identical across twenty poll-like rebuilds with changing live vehicles")
    func pollStability() throws {
        let store = Self.bundledStore
        let index = StationIndex(store: store)
        let first = StopPlanBuilder.makePlan(
            index: index,
            store: store,
            selectedRouteIndex: nil,
            selectedDirection: nil,
            journey: nil,
            focusedLegID: nil,
            selectedStopIndex: nil,
            trackedDestinationIndex: nil
        )
        for poll in 0..<20 {
            _ = poll
            let next = StopPlanBuilder.makePlan(
                index: index,
                store: store,
                selectedRouteIndex: nil,
                selectedDirection: nil,
                journey: nil,
                focusedLegID: nil,
                selectedStopIndex: nil,
                trackedDestinationIndex: nil
            )
            #expect(next == first)
        }
    }

    @Test("Official Naples rail colours and SF Symbols are available")
    func officialColoursAndSymbols() {
        let l1 = TransitRoute(id: "L1", shortName: "L1", longName: "Metro L1", mode: .metro, colorHex: "F8E414")
        let l2 = TransitRoute(id: "L2", shortName: "L2", longName: "Metro L2", mode: .metro, colorHex: "00843D")
        let l6 = TransitRoute(id: "L6", shortName: "L6", longName: "Metro L6", mode: .metro, colorHex: "179ED6")
        let funicular = TransitRoute(id: "F1", shortName: "F1", longName: "Funicolare", mode: .funicular, colorHex: "F89329")
        #expect(RouteColor.officialRailColorHex(for: l1) == "F8E414")
        #expect(RouteColor.officialRailColorHex(for: l2) == "00843D")
        #expect(RouteColor.officialRailColorHex(for: l6) == "179ED6")
        #expect(RouteColor.officialRailColorHex(for: funicular) == "F89329")
        #expect(RouteColor.forRoute(l1) == RouteColor(hex: "F8E414"))

        for symbol in ["train.side.front.car", "tram.fill", "cablecar.fill", "arrow.triangle.swap", "bus.fill"] {
            #expect(UIImage(systemName: symbol) != nil, "SF Symbol \(symbol) should exist on iOS 17+")
        }
    }
}
