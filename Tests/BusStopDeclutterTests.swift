import Testing
import Foundation
@testable import HowToGo

@Suite("Bus stop declutter and numbering")
@MainActor
struct BusStopDeclutterTests {
    @Test("Declutter low keeps first/last/boarding/alighting and about every fifth")
    func lowTier() {
        let total = 20
        let boarding = 3
        let alighting = 12
        let shown = (1...total).filter { position in
            BusStopDeclutter.low.shouldShow(
                position: position, total: total,
                isBoarding: position == boarding,
                isAlighting: position == alighting
            )
        }
        #expect(shown.contains(1), "first stop always shown")
        #expect(shown.contains(total), "last stop always shown")
        #expect(shown.contains(boarding), "boarding always shown")
        #expect(shown.contains(alighting), "alighting always shown")
        // About every fifth between boarding and alighting.
        let mid = shown.filter { $0 > boarding && $0 < alighting }
        #expect(!mid.isEmpty, "some mid-segment stops shown at low tier")
        #expect(mid.allSatisfy { $0 % 5 == 0 || $0 == boarding + 1 || $0 == alighting - 1 })
    }

    @Test("Declutter medium keeps every second stop")
    func mediumTier() {
        let total = 10
        let shown = (1...total).filter { position in
            BusStopDeclutter.medium.shouldShow(
                position: position, total: total,
                isBoarding: false, isAlighting: false
            )
        }
        #expect(shown.contains(1))
        #expect(shown.contains(total))
        // Medium keeps every second position (2, 4, 6, ...) plus first/last.
        #expect(shown.allSatisfy { $0 % 2 == 0 || $0 == 1 || $0 == total })
    }

    @Test("Declutter high keeps every stop")
    func highTier() {
        let total = 12
        let shown = (1...total).filter { position in
            BusStopDeclutter.high.shouldShow(
                position: position, total: total, isBoarding: false, isAlighting: false
            )
        }
        #expect(shown.count == total)
        #expect(shown == Array(1...total))
    }

    @Test("Display priority: selected required, boarding/alighting high, faded low")
    func displayPriority() {
        #expect(BusStopDeclutter.low.displayPriority(isSelected: true, role: .outside) == .required)
        #expect(BusStopDeclutter.medium.displayPriority(isSelected: false, role: .boarding) == .defaultHigh)
        #expect(BusStopDeclutter.high.displayPriority(isSelected: false, role: .alighting) == .defaultHigh)
        #expect(BusStopDeclutter.low.displayPriority(isSelected: false, role: .outside) == .defaultLow)
    }
}

@Suite("Bus stop numbering")
@MainActor
struct BusStopNumberingTests {
    @Test("Strictly ordered numbers, each stop once, count equals stopIndices")
    func orderedAndUnique() throws {
        let store = try fixtureStore()
        var found = false
        for routeIndex in store.routes.indices {
            for direction in store.directions(for: routeIndex) where direction.stopIndices.count >= 4 {
                found = true
                let numbering = BusStopNumbering.numbering(
                    for: direction.stopIndices,
                    boardingStopIndex: direction.stopIndices.first,
                    alightingStopIndex: direction.stopIndices.last
                )
                #expect(numbering.count == direction.stopIndices.count, "one entry per stop")
                let seen = numbering.values.flatMap(\.numbers)
                // Non-loop directions: no position number repeated across stops.
                #expect(Set(seen).count == seen.count)
                // Positions strictly 1...N in direction order.
                var ordered: [Int] = []
                for stopIndex in direction.stopIndices {
                    ordered.append(try #require(numbering[stopIndex]?.numbers.first))
                }
                #expect(ordered == Array(1...direction.stopIndices.count))
                break
            }
            if found { break }
        }
        guard found else { return } // No direction with >= 4 stops in fixture
    }

    @Test("Loop stop appearing twice shows both numbers on one marker")
    func loopStopShowsBothNumbers() throws {
        // A direction that loops back through stop 3: positions 1..5 then 3
        // again at position 6, so stop 3 carries "3 · 6".
        let stopIndices = [10, 11, 3, 12, 13, 3]
        let numbering = BusStopNumbering.numbering(
            for: stopIndices,
            boardingStopIndex: stopIndices.first,
            alightingStopIndex: stopIndices.last
        )
        let entry = try #require(numbering[3])
        #expect(entry.numbers == [3, 6], "loop stop carries both position numbers")
        #expect(entry.label == "3 · 6", "label joins numbers with ' · '")
        #expect(entry.isFirst == false)
        // Last occurrence (position 6) is the last stop of the direction.
        #expect(entry.isLast == true)

        let first = try #require(numbering[10])
        #expect(first.numbers == [1])
        #expect(first.isFirst)
        let last = try #require(numbering[3])
        // The final occurrence (position 6) is the last stop of the direction.
        #expect(last.numbers.contains(6))
    }

    @Test("First and last stops are flagged")
    func firstLastFlagged() throws {
        let store = try fixtureStore()
        var found = false
        for routeIndex in store.routes.indices {
            for direction in store.directions(for: routeIndex) where direction.stopIndices.count >= 2 {
                found = true
                let numbering = BusStopNumbering.numbering(
                    for: direction.stopIndices,
                    boardingStopIndex: nil,
                    alightingStopIndex: nil
                )
                let firstStopIndex = try #require(direction.stopIndices.first)
                let lastStopIndex = try #require(direction.stopIndices.last)
                let first = try #require(numbering[firstStopIndex])
                let last = try #require(numbering[lastStopIndex])
                #expect(first.isFirst)
                #expect(last.isLast)
                #expect(first.numbers.contains(1))
                #expect(last.numbers.contains(direction.stopIndices.count))
                break
            }
            if found { break }
        }
        #expect(found, "fixture should have a direction with at least 2 stops")
    }

    private func fixtureStore() throws -> TransitStore {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try TransitStore(contentsOf: url)
    }
}
