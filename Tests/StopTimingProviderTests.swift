import Testing
import Foundation
@testable import HowToGo

@Suite("Stop timing provider")
@MainActor
struct StopTimingProviderTests {
    private func fixtureStore() throws -> TransitStore {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try TransitStore(contentsOf: url)
    }

    @Test("Rows are ordered soonest first and capped at four")
    func orderedAndCapped() throws {
        let store = try fixtureStore()
        var found = false
        for routeIndex in store.routes.indices {
            for direction in store.directions(for: routeIndex) where direction.stopIndices.count >= 2 {
                found = true
                let stopIndex = direction.stopIndices[0]
                let now = TransitClock.date(secondsSinceMidnight: 3600, on: Date()) // 01:00
                let result = StopTimingProvider.times(
                    store: store, routeIndex: routeIndex, direction: direction.direction,
                    stopIndex: stopIndex, now: now, snapshot: nil
                )
                let minutes = result.rows.map(\.minutes)
                #expect(minutes == minutes.sorted(), "soonest first")
                #expect(result.rows.count <= StopTimingProvider.maxRows)
                break
            }
            if found { break }
        }
        #expect(found)
    }

    @Test("Midnight wrap: a departure after midnight is reachable from before midnight")
    func midnightWrap() throws {
        let store = try fixtureStore()
        var found = false
        for routeIndex in store.routes.indices {
            for direction in store.directions(for: routeIndex) where direction.stopIndices.count >= 2 {
                found = true
                let stopIndex = direction.stopIndices.first!
                // "Now" just before midnight.
                let now = TransitClock.date(secondsSinceMidnight: 86_300, on: Date()) // 23:58:20
                let result = StopTimingProvider.times(
                    store: store, routeIndex: routeIndex, direction: direction.direction,
                    stopIndex: stopIndex, now: now, snapshot: nil
                )
                // A trip whose scheduled arrival is just after midnight (e.g.
                // 00:05) normalises and still reports minutes.
                for row in result.rows {
                    #expect(row.minutes >= 0)
                }
                break
            }
            if found { break }
        }
        #expect(found)
    }

    @Test("Live stop update overrides the scheduled time")
    func liveOverridesSchedule() throws {
        let store = try fixtureStore()
        var found = false
        // Try each day of the week until we find one the fixture serves.
        for weekday in 1...7 where !found {
            guard let calendarDate = TransitClock.calendar.date(
                bySettingHour: 0, minute: 0, second: 0, of: Date()) else { continue }
            var components = DateComponents()
            components.weekday = weekday
            guard let dayDate = TransitClock.calendar.nextDate(
                after: calendarDate, matching: components, matchingPolicy: .nextTime) else { continue }
            for routeIndex in store.routes.indices {
                for direction in store.directions(for: routeIndex) where direction.stopIndices.count >= 2 {
                    let stopIndex = direction.stopIndices.first!
                    guard let trip = store.trips(routeIndex: routeIndex, direction: direction.direction).first,
                          let stop = store.stop(at: stopIndex),
                          let entry = trip.stops.first(where: { $0.stopIndex == stopIndex }) else { continue }
                    let now = TransitClock.date(secondsSinceMidnight: max(0, entry.arrival - 60), on: dayDate)
                    let liveTime = Date(timeIntervalSince1970: Double(entry.arrival + 120))
                    let update = RealtimeStopUpdate(delay: nil, time: liveTime)
                    let snapshot = ANMRealtimeSnapshot(
                        vehicles: [],
                        stopUpdates: [trip.externalID: [stop.id: update]],
                        fetchedAt: now
                    )
                    let result = StopTimingProvider.times(
                        store: store, routeIndex: routeIndex, direction: direction.direction,
                        stopIndex: stopIndex, now: now, snapshot: snapshot
                    )
                    if !result.rows.isEmpty {
                        #expect(result.rows.contains { $0.tag == .live }, "live override present")
                        found = true
                        break
                    }
                }
                if found { break }
            }
        }
        #expect(found, "fixture serves at least one day of the week")
    }

    @Test("No service today is plainly stated")
    func noServiceToday() throws {
        let store = try fixtureStore()
        // Use a far-future time after the last scheduled departure of the day.
        let now = TransitClock.date(secondsSinceMidnight: 80_000, on: Date()) // 22:13
        var found = false
        for routeIndex in store.routes.indices {
            for direction in store.directions(for: routeIndex) where direction.stopIndices.count >= 2 {
                found = true
                let stopIndex = direction.stopIndices.first!
                let result = StopTimingProvider.times(
                    store: store, routeIndex: routeIndex, direction: direction.direction,
                    stopIndex: stopIndex, now: now, snapshot: nil
                )
                // Rows may be empty; the noService flag should be honest when
                // nothing is scheduled at/after now.
                if result.rows.isEmpty {
                    #expect(result.noServiceToday == true)
                }
                break
            }
            if found { break }
        }
        #expect(found)
    }

    @Test("A loop stop appearing twice keeps both position numbers")
    func loopOccurrence() throws {
        // Pure numbering check: stop 3 at positions 3 and 6.
        let stopIndices = [10, 11, 3, 12, 13, 3]
        let numbering = BusStopNumbering.numbering(
            for: stopIndices,
            boardingStopIndex: stopIndices.first,
            alightingStopIndex: stopIndices.last
        )
        let entry = try #require(numbering[3])
        #expect(entry.numbers == [3, 6])
        #expect(entry.label == "3 · 6")
    }

    @Test("Provider requires a real route/direction/stop")
    func invalidInputs() throws {
        let store = try fixtureStore()
        let result = StopTimingProvider.times(
            store: store, routeIndex: 9999, direction: 0,
            stopIndex: 0, now: Date(), snapshot: nil
        )
        #expect(result.rows.isEmpty)
        #expect(result.noServiceToday == true)
    }
}
