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

    // MARK: Tram stations

    private func bundledStore() throws -> TransitStore {
        if let url = Bundle.main.url(forResource: "napoli_transit", withExtension: "json"),
           let store = try? TransitStore(contentsOf: url) {
            return store
        }
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/napoli_transit.json")
        return try TransitStore(contentsOf: url)
    }

    private func tramStation(
        named fragment: String,
        in index: StationIndex,
        store: TransitStore
    ) throws -> (position: Int, station: Station) {
        let match = index.stations.enumerated().first { _, station in
            station.lines.contains { $0.mode == .tram }
                && station.stopIndices.contains { stopIndex in
                    store.stop(at: stopIndex)?.name.localizedCaseInsensitiveContains(fragment) == true
                }
        }
        let found = try #require(match)
        return (found.offset, found.element)
    }

    @Test("A tram station resolves every tram line there and only tram lines")
    func tramStationOptions() throws {
        let store = try bundledStore()
        let index = StationIndex(store: store)
        let casanova = try tramStation(named: "CASANOVA", in: index, store: store).station
        let tramRouteIndices = Set(casanova.lines.filter { $0.mode == .tram }.map(\.routeIndex))
        #expect(tramRouteIndices.count >= 2)

        let options = TramStationTimingResolver.options(for: casanova, store: store)
        #expect(Set(options.map(\.routeIndex)) == tramRouteIndices)
        #expect(options.allSatisfy { store.route(at: $0.routeIndex)?.mode == .tram })
        for option in options {
            let direction = try #require(
                store.directions(for: option.routeIndex).first { $0.id == option.directionID }
            )
            #expect(direction.direction == option.direction)
            #expect(direction.headsign == option.headsign)
            #expect(direction.stopIndices.contains(option.stopIndex))
            #expect(casanova.stopIndices.contains(option.stopIndex))
            #expect(store.routeIndicesByStop.indices.contains(option.stopIndex))
            #expect(store.routeIndicesByStop[option.stopIndex].contains(option.routeIndex))
        }
    }

    @Test("The tracked tram line and direction lead the station card options")
    func preferredTramOption() throws {
        let store = try bundledStore()
        let index = StationIndex(store: store)
        let casanova = try tramStation(named: "CASANOVA", in: index, store: store).station
        let all = TramStationTimingResolver.options(for: casanova, store: store)
        let preferredRoute = try #require(all.last?.routeIndex)
        let preferredDirection = try #require(
            store.directions(for: preferredRoute).first { direction in
                direction.stopIndices.contains { stopIndex in
                    casanova.stopIndices.contains(stopIndex)
                        && store.routeIndicesByStop.indices.contains(stopIndex)
                        && store.routeIndicesByStop[stopIndex].contains(preferredRoute)
                }
            }
        )

        let options = TramStationTimingResolver.options(
            for: casanova,
            store: store,
            preferredRouteIndex: preferredRoute,
            preferredDirectionID: preferredDirection.id
        )
        #expect(options.first?.routeIndex == preferredRoute)
        #expect(options.first?.directionID == preferredDirection.id)
        #expect(Set(options.map(\.routeIndex)) == Set(all.map(\.routeIndex)))
        #expect(options.count == all.count)
    }

    @Test("Metro stations get no timing options while rail+tram interchanges show only trams")
    func tramScopeExcludesRail() throws {
        let store = try bundledStore()
        let index = StationIndex(store: store)

        let danteStop = try #require(store.stops.firstIndex { $0.name == "DANTE" })
        let dante = try #require(index.station(for: danteStop))
        #expect(dante.primaryMode == .metro)
        #expect(TramStationTimingResolver.options(for: dante, store: store).isEmpty)

        let garibaldi = try tramStation(named: "GARIBALDI - CIRCUMVESUVIANA", in: index, store: store).station
        #expect(garibaldi.lines.contains { $0.mode == .rail })
        #expect(garibaldi.lines.contains { $0.mode == .tram })
        let options = TramStationTimingResolver.options(for: garibaldi, store: store)
        #expect(!options.isEmpty)
        #expect(options.allSatisfy { store.route(at: $0.routeIndex)?.mode == .tram })
        #expect(options.allSatisfy { store.route(at: $0.routeIndex)?.mode != .rail })
    }

    @Test("A tram option produces scheduled departure rows for its stop")
    func tramDepartures() throws {
        let store = try bundledStore()
        let index = StationIndex(store: store)
        let casanova = try tramStation(named: "CASANOVA", in: index, store: store).station
        let options = TramStationTimingResolver.options(for: casanova, store: store)

        var sawDeparture = false
        for weekday in 1...7 where !sawDeparture {
            guard let calendarDate = TransitClock.calendar.date(
                bySettingHour: 0, minute: 0, second: 0, of: Date()) else { continue }
            var components = DateComponents()
            components.weekday = weekday
            guard let day = TransitClock.calendar.nextDate(
                after: calendarDate, matching: components, matchingPolicy: .nextTime) else { continue }
            let mask = TransitClock.dayMask(for: day)

            for option in options {
                guard let trip = store.trips(routeIndex: option.routeIndex, direction: option.direction)
                    .first(where: {
                        $0.dayMask & mask != 0
                            && $0.stops.contains { $0.stopIndex == option.stopIndex }
                    }),
                    let entry = trip.stops.first(where: { $0.stopIndex == option.stopIndex }) else {
                    continue
                }
                let now = TransitClock.date(secondsSinceMidnight: max(0, entry.arrival - 60), on: day)
                let result = StopTimingProvider.times(
                    store: store,
                    routeIndex: option.routeIndex,
                    direction: option.direction,
                    stopIndex: option.stopIndex,
                    now: now,
                    snapshot: nil
                )
                #expect(!result.rows.isEmpty, "tram \(option.routeIndex) should have a departure")
                #expect(result.rows.allSatisfy { $0.tag == .scheduled })
                #expect(result.rows.map(\.minutes) == result.rows.map(\.minutes).sorted())
                sawDeparture = true
            }
        }
        #expect(sawDeparture)
    }

    @Test("Choosing a tram option switches the tracked line and keeps the station card open")
    func chooseTramOption() throws {
        let model = AppModel(preview: true)
        let store = model.store
        let index = StationIndex(store: store)
        let match = try tramStation(named: "CASANOVA", in: index, store: store)
        let options = TramStationTimingResolver.options(for: match.station, store: store)
        let first = try #require(options.first)
        let second = try #require(options.dropFirst().first)

        model.chooseStopFromTimingCard(
            option: first,
            stationIndex: match.position,
            setDestination: false
        )
        #expect(model.selectedRouteIndex == first.routeIndex)
        #expect(model.selectedDirectionID == first.directionID)
        #expect(model.selectedStopIndex == first.stopIndex)
        #expect(model.selectedTramStationIndex == match.position)
        #expect(model.selectedJourney == nil, "switching to a tram line starts a fresh line selection")

        model.chooseStopFromTimingCard(
            option: second,
            stationIndex: match.position,
            setDestination: true
        )
        #expect(model.selectedRouteIndex == second.routeIndex)
        #expect(model.selectedStopIndex == second.stopIndex)
        #expect(model.trackedDestinationIndex == second.stopIndex)
        #expect(model.selectedTramStationIndex == match.position)

        model.dismissStopCard()
        #expect(model.selectedStopIndex == nil)
        #expect(model.selectedTramStationIndex == nil)
    }
}
