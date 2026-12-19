import XCTest
import CoreLocation
@testable import HowToGo

final class WidgetDataTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "widget-data-tests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    func testSavedPlacesAreReadableFromTheSharedStorage() {
        let places = [
            SavedPlace(name: "Home", latitude: 40.845, longitude: 14.255),
            SavedPlace(name: "Work", latitude: 40.851, longitude: 14.261)
        ]
        SavedPlaceStorage.save(places, to: defaults)
        XCTAssertEqual(SavedPlaceStorage.load(from: defaults).map(\.name), ["Home", "Work"])
        XCTAssertEqual(SavedPlaceStorage.appGroupID, "group.com.emad.howtogo")
    }

    func testLastKnownLocationUpdatesAndDetectsSignificantMoves() throws {
        let first = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 40.845, longitude: 14.255),
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertTrue(SharedLocationStore.record(first, defaults: defaults))
        let stored = try XCTUnwrap(SharedLocationStore.lastKnown(from: defaults))
        XCTAssertEqual(stored.latitude, 40.845, accuracy: 0.000_001)
        XCTAssertEqual(stored.longitude, 14.255, accuracy: 0.000_001)

        let tinyMove = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 40.845_1, longitude: 14.255_1),
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertFalse(SharedLocationStore.record(tinyMove, defaults: defaults))

        let realMove = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 40.851, longitude: 14.261),
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: Date()
        )
        XCTAssertTrue(SharedLocationStore.record(realMove, defaults: defaults))
        XCTAssertEqual(
            SharedLocationStore.lastKnown(from: defaults)?.latitude ?? 0,
            40.851,
            accuracy: 0.000_001
        )
    }

    func testNearestSavedPlaceUsesTheLastKnownLocation() {
        let home = SavedPlace(name: "Home", latitude: 40.845, longitude: 14.255)
        let work = SavedPlace(name: "Work", latitude: 40.860, longitude: 14.270)

        let nearHome = SavedPlaceSelection.nearest(
            to: CLLocationCoordinate2D(latitude: 40.845_2, longitude: 14.255_2),
            in: [work, home]
        )
        XCTAssertEqual(nearHome?.name, "Home")

        let nearWork = SavedPlaceSelection.nearest(
            to: CLLocationCoordinate2D(latitude: 40.860_1, longitude: 14.270_1),
            in: [home, work]
        )
        XCTAssertEqual(nearWork?.name, "Work")

        XCTAssertNil(SavedPlaceSelection.nearest(to: nil, in: [home, work]))
    }

    func testTimelineRefreshStaysInsideTheRequestedWindow() {
        XCTAssertGreaterThanOrEqual(SharedLocationStore.timelineMinutes, 15)
        XCTAssertLessThanOrEqual(SharedLocationStore.timelineMinutes, 30)
    }

    // MARK: - Round 8 Step 8: versioned widget payload

    private func sampleTrip(now: Date) -> WidgetCurrentTrip {
        WidgetCurrentTrip(
            journeyID: "trip-1",
            lineName: "L1",
            headsign: "Piscinola",
            mode: .metro,
            routeColorHex: "F2C14E",
            destinationName: "Piazza Garibaldi",
            instruction: "Stay on for 3 stops",
            nextStep: "Get off at Museo",
            phaseTitle: "On board",
            symbolName: "tram.fill.tunnel",
            progress: 0.4,
            stopsRemaining: 3,
            arrival: now.addingTimeInterval(12 * 60)
        )
    }

    private func samplePayload(now: Date) -> WidgetPayload {
        let station = SavedPlace(
            id: "stop-1",
            name: "Duomo",
            subtitle: "Linea 1",
            latitude: 40.8476,
            longitude: 14.2617,
            stopID: "ANM:6348"
        )
        return WidgetPayload(
            generatedAt: now,
            savedPlaces: [
                SavedPlace(id: "home", name: "Home", latitude: 40.8437, longitude: 14.2527),
                station
            ],
            lastKnownLocation: SharedLocation(latitude: 40.845, longitude: 14.255, updatedAt: now),
            favouriteStop: WidgetFavouriteStop(
                placeID: station.id,
                name: station.name,
                stopID: "ANM:6348",
                latitude: station.latitude,
                longitude: station.longitude
            ),
            nextDepartures: [
                WidgetDeparture(
                    id: "dep-1",
                    lineName: "L1",
                    headsign: "Piscinola",
                    mode: .metro,
                    departure: now.addingTimeInterval(4 * 60),
                    stopName: "Duomo",
                    colorHex: "F2C14E"
                )
            ],
            currentTrip: sampleTrip(now: now)
        )
    }

    func testWidgetPayloadRoundTripsSavedPlacesDeparturesAndTrip() throws {
        let now = Date(timeIntervalSince1970: 1_797_240_000)
        let payload = samplePayload(now: now)
        WidgetPayloadStore.save(payload, to: defaults)

        let loaded = try XCTUnwrap(WidgetPayloadStore.load(from: defaults))
        XCTAssertEqual(loaded.version, WidgetPayload.currentVersion)
        XCTAssertEqual(loaded.generatedAt, now)
        XCTAssertEqual(loaded.savedPlaces, payload.savedPlaces)
        XCTAssertEqual(loaded.lastKnownLocation, payload.lastKnownLocation)
        XCTAssertEqual(loaded.favouriteStop, payload.favouriteStop)
        XCTAssertEqual(loaded.nextDepartures, payload.nextDepartures)
        XCTAssertEqual(loaded.currentTrip, payload.currentTrip)
        XCTAssertEqual(loaded, payload)
    }

    func testWidgetPayloadSaveStampsTheCurrentSchemaVersion() throws {
        let now = Date(timeIntervalSince1970: 1_797_240_000)
        var stale = samplePayload(now: now)
        stale.version = 99
        WidgetPayloadStore.save(stale, to: defaults)

        let loaded = try XCTUnwrap(WidgetPayloadStore.load(from: defaults))
        XCTAssertEqual(loaded.version, WidgetPayload.currentVersion)
        XCTAssertEqual(loaded.savedPlaces, stale.savedPlaces)
    }

    func testWidgetPayloadRejectsUnknownVersionsMissingAndCorruptData() throws {
        let now = Date(timeIntervalSince1970: 1_797_240_000)
        XCTAssertNil(WidgetPayloadStore.load(from: defaults), "missing payload means setup required")

        var future = samplePayload(now: now)
        future.version = WidgetPayload.currentVersion + 1
        let futureData = try JSONEncoder().encode(future)
        defaults.set(futureData, forKey: WidgetPayloadStore.storageKey)
        XCTAssertNil(WidgetPayloadStore.load(from: defaults), "a newer payload version must not be half-decoded")

        defaults.set(Data("not-json".utf8), forKey: WidgetPayloadStore.storageKey)
        XCTAssertNil(WidgetPayloadStore.load(from: defaults))

        WidgetPayloadStore.save(samplePayload(now: now), to: defaults)
        XCTAssertNotNil(WidgetPayloadStore.load(from: defaults))
        WidgetPayloadStore.clear(from: defaults)
        XCTAssertNil(WidgetPayloadStore.load(from: defaults))
    }

    func testWidgetPayloadEmptyHasNoPlacesDeparturesOrTripState() {
        let empty = WidgetPayload.empty
        XCTAssertEqual(empty.version, WidgetPayload.currentVersion)
        XCTAssertTrue(empty.savedPlaces.isEmpty)
        XCTAssertTrue(empty.nextDepartures.isEmpty)
        XCTAssertNil(empty.favouriteStop)
        XCTAssertNil(empty.currentTrip)
        XCTAssertNil(empty.lastKnownLocation)
    }

    func testWidgetPayloadSampleIsPopulatedForPlaceholdersAndSnapshots() {
        let now = Date(timeIntervalSince1970: 1_797_240_000)
        let sample = WidgetPayload.sample(now: now)
        XCTAssertFalse(sample.savedPlaces.isEmpty)
        XCTAssertNotNil(sample.favouriteStop)
        XCTAssertNotNil(sample.lastKnownLocation)
        XCTAssertFalse(sample.nextDepartures.isEmpty)
        XCTAssertNotNil(sample.currentTrip)
        XCTAssertTrue(sample.nextDepartures.allSatisfy { $0.departure > now })
        XCTAssertEqual(sample.version, WidgetPayload.currentVersion)
    }

    func testWidgetPayloadContentComparisonIgnoresTimestampOnly() {
        let now = Date(timeIntervalSince1970: 1_797_240_000)
        let first = samplePayload(now: now)
        var regenerated = first
        regenerated.generatedAt = now.addingTimeInterval(60)
        XCTAssertTrue(first.hasSameContent(as: regenerated))

        var changed = regenerated
        changed.savedPlaces.append(
            SavedPlace(id: "work", name: "Work", latitude: 40.851, longitude: 14.261)
        )
        XCTAssertFalse(first.hasSameContent(as: changed))

        var tripEnded = regenerated
        tripEnded.currentTrip = nil
        XCTAssertFalse(first.hasSameContent(as: tripEnded))
    }

    // MARK: - Favourite stop, departures and current trip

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

    func testPublisherPicksTheFirstSavedStopAndListsUpcomingDepartures() throws {
        let store = try bundledStore()
        let home = SavedPlace(id: "home", name: "Home", latitude: 40.8437, longitude: 14.2527)
        let duomo = SavedPlace(
            id: "duomo",
            name: "Duomo",
            subtitle: "Linea 1",
            latitude: 40.8476,
            longitude: 14.2617,
            stopID: "ANM:6348"
        )
        // Wednesday 2026-12-16 at 12:00 Naples time.
        let noon = try XCTUnwrap(
            TransitClock.calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12, minute: 0))
        )
        let payload = WidgetPayloadPublisher.makePayload(
            savedPlaces: [home, duomo],
            lastKnown: nil,
            store: store,
            now: noon,
            currentTrip: nil
        )
        XCTAssertEqual(payload.version, WidgetPayload.currentVersion)
        XCTAssertEqual(payload.savedPlaces.map(\.id), ["home", "duomo"])
        XCTAssertEqual(payload.favouriteStop?.placeID, "duomo")
        XCTAssertEqual(payload.favouriteStop?.stopID, "ANM:6348")
        XCTAssertNil(payload.currentTrip)
        XCTAssertFalse(payload.nextDepartures.isEmpty, "the bundled timetable should have midday departures at Duomo")
        XCTAssertLessThanOrEqual(payload.nextDepartures.count, 3)
        XCTAssertEqual(
            payload.nextDepartures.map(\.departure),
            payload.nextDepartures.map(\.departure).sorted()
        )
        XCTAssertTrue(payload.nextDepartures.allSatisfy { $0.departure >= noon })
        XCTAssertTrue(payload.nextDepartures.allSatisfy { $0.stopName == "DUOMO" })
        XCTAssertEqual(
            Set(payload.nextDepartures.map(\.id)).count,
            payload.nextDepartures.count,
            "departure ids must be stable and unique"
        )
    }

    func testPublisherWithoutASavedStopHasNoFavouriteOrDepartures() throws {
        let store = try bundledStore()
        let home = SavedPlace(id: "home", name: "Home", latitude: 40.8437, longitude: 14.2527)
        let unknownStop = SavedPlace(
            id: "unknown",
            name: "Old stop",
            latitude: 40.84,
            longitude: 14.25,
            stopID: "MISSING:0"
        )
        let now = Date(timeIntervalSince1970: 1_797_240_000)
        let payload = WidgetPayloadPublisher.makePayload(
            savedPlaces: [home, unknownStop],
            lastKnown: nil,
            store: store,
            now: now,
            currentTrip: nil
        )
        XCTAssertNil(WidgetDeparturePlanner.favouriteStop(in: [home, unknownStop], store: store))
        XCTAssertNil(payload.favouriteStop)
        XCTAssertTrue(payload.nextDepartures.isEmpty)
    }

    /// The small fixture has a deterministic 08:00 R1 ride from stop 1 to
    /// stop 3 on its service day; it is only used to verify the trip mapping.
    func testPublisherMapsAFollowedJourneyToTheTripWidgetState() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        let store = try TransitStore(contentsOf: url)
        let departure = Date(timeIntervalSince1970: 1_797_240_000)
        let ride = TransitJourneyLeg.ride(
            id: "ride-1",
            routeIndex: 0,
            direction: 0,
            boardingStopIndex: 1,
            alightingStopIndex: 3,
            departure: departure,
            arrival: departure.addingTimeInterval(10 * 60),
            minutes: 10,
            stopCount: 2,
            routeShortName: "R1",
            headsign: "Destinazione",
            mode: .bus,
            coordinates: []
        )
        let journey = TransitJourney(
            id: "journey-1",
            legs: [ride],
            departure: departure,
            arrival: departure.addingTimeInterval(10 * 60),
            totalMinutes: 10,
            walkMinutes: 0,
            waitMinutes: 0,
            transferCount: 0,
            transfers: []
        )
        let instruction = TripNavigationInstruction(
            primary: "Stay on for 2 stops",
            next: "Get off at stop 3",
            turnHint: nil,
            symbol: "bus.fill",
            phaseTitle: "On board",
            arrival: departure.addingTimeInterval(10 * 60),
            progress: 0.35,
            isOffRoute: false
        )

        XCTAssertNil(
            WidgetPayloadPublisher.makeCurrentTrip(
                isRiding: false,
                journey: journey,
                rideIndex: 0,
                navigation: instruction,
                destinationName: "Destinazione",
                store: store,
                stopsRemaining: 2,
                now: departure
            ),
            "no current trip should be published while idle"
        )

        let trip = try XCTUnwrap(
            WidgetPayloadPublisher.makeCurrentTrip(
                isRiding: true,
                journey: journey,
                rideIndex: 0,
                navigation: instruction,
                destinationName: "Destinazione",
                store: store,
                stopsRemaining: 2,
                now: departure
            )
        )
        XCTAssertEqual(trip.journeyID, "journey-1")
        XCTAssertEqual(trip.lineName, "R1")
        XCTAssertEqual(trip.headsign, "Destinazione")
        XCTAssertEqual(trip.mode, .bus)
        XCTAssertEqual(trip.instruction, "Stay on for 2 stops")
        XCTAssertEqual(trip.nextStep, "Get off at stop 3")
        XCTAssertEqual(trip.phaseTitle, "On board")
        XCTAssertEqual(trip.symbolName, "bus.fill")
        XCTAssertEqual(trip.progress, 0.35, accuracy: 0.000_1)
        XCTAssertEqual(trip.stopsRemaining, 2)
        XCTAssertEqual(trip.arrival, departure.addingTimeInterval(10 * 60))
    }
}
