import XCTest
@testable import HowToGo

final class WatchSyncTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_797_240_000)

    func testSavedPlacesRoundTripInOrder() throws {
        let places = [
            SavedPlace(id: "a", name: "Home", subtitle: "Via Roma", latitude: 40.84, longitude: 14.25, stopID: "s1"),
            SavedPlace(id: "b", name: "Work", latitude: 40.85, longitude: 14.26),
        ]
        let payload = places.map(WatchSavedPlace.init)

        let data = try XCTUnwrap(WatchPayloadCodec.encode(payload))
        let decoded = try XCTUnwrap(WatchPayloadCodec.decode([WatchSavedPlace].self, from: data))

        XCTAssertEqual(decoded.map(\.id), ["a", "b"])
        XCTAssertEqual(decoded.map(\.name), ["Home", "Work"])
        XCTAssertEqual(decoded[0].subtitle, "Via Roma")
        XCTAssertEqual(decoded[0].latitude, 40.84, accuracy: 0.000_001)
        XCTAssertEqual(decoded[0].longitude, 14.25, accuracy: 0.000_001)
    }

    func testTripSnapshotRoundTripKeepsLivePresentation() throws {
        let state = TripActivityAttributes.ContentState(
            phase: .onBoard,
            routeShortName: "R5",
            headsign: "Ospedale",
            lineColorHex: "FF0000",
            boardingStopName: "Piazza Dante",
            alightingStopName: "Museo",
            departure: base,
            arrival: base.addingTimeInterval(600),
            updatedAt: base.addingTimeInterval(120),
            minutesToDeparture: 0,
            stopsAway: nil,
            stopsRemaining: 3,
            isRealtime: true,
            message: "Get off in 3 stops",
            legIndex: 2,
            legCount: 3
        )
        let snapshot = WatchTripSnapshot(journeyID: "journey-1", state: state)

        let data = try XCTUnwrap(WatchPayloadCodec.encode(snapshot))
        let decoded = try XCTUnwrap(WatchPayloadCodec.decode(WatchTripSnapshot.self, from: data))

        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.journeyID, "journey-1")
        XCTAssertEqual(decoded.phase, .onBoard)
        XCTAssertEqual(decoded.lineColorHex, "FF0000")
        XCTAssertEqual(decoded.stopsRemaining, 3)
        XCTAssertEqual(decoded.legIndex, 2)
        XCTAssertEqual(decoded.legCount, 3)
        XCTAssertTrue(decoded.isRealtime)
        XCTAssertFalse(decoded.isScheduled)
        XCTAssertFalse(decoded.isFinished)
    }

    func testEveryTripPhaseHasAWatchTitleAndSymbol() {
        let phases: [TripPhase] = [
            .walkingToStop, .waitingAtStop, .onBoard, .transferWalk, .arrived,
        ]
        for phase in phases {
            let state = TripActivityAttributes.ContentState(
                phase: phase,
                routeShortName: "R1",
                headsign: "Destinazione",
                lineColorHex: nil,
                boardingStopName: "A",
                alightingStopName: "B",
                departure: base,
                arrival: base.addingTimeInterval(600),
                updatedAt: base,
                minutesToDeparture: 1,
                stopsAway: nil,
                stopsRemaining: nil,
                isRealtime: false,
                message: "Test",
                legIndex: 1,
                legCount: 1
            )
            let snapshot = WatchTripSnapshot(journeyID: "j", state: state)
            XCTAssertEqual(snapshot.phase.rawValue, phase.rawValue)
            XCTAssertFalse(snapshot.phase.title.isEmpty)
            XCTAssertFalse(snapshot.phase.symbol.isEmpty)
        }
        XCTAssertTrue(WatchTripSnapshot(
            journeyID: "j",
            phase: .arrived,
            routeShortName: "R1",
            headsign: "Destinazione",
            lineColorHex: nil,
            boardingStopName: "A",
            alightingStopName: "B",
            departure: base,
            arrival: base,
            updatedAt: base,
            minutesToDeparture: 0,
            stopsRemaining: 0,
            stopsAway: nil,
            message: "You have arrived",
            isRealtime: false,
            legIndex: 1,
            legCount: 1
        ).isFinished)
    }

    func testRouteRequestRoundTripKeepsIDAndCoordinates() throws {
        let place = WatchSavedPlace(
            id: "saved-1",
            name: "Campi Flegrei",
            subtitle: "Station",
            latitude: 40.8279,
            longitude: 14.1893
        )
        let request = WatchRouteRequest(place: place, requestedAt: base)

        let data = try XCTUnwrap(WatchPayloadCodec.encode(request))
        let decoded = try XCTUnwrap(WatchPayloadCodec.decode(WatchRouteRequest.self, from: data))

        XCTAssertEqual(decoded, request)
        XCTAssertEqual(decoded.placeID, "saved-1")
        XCTAssertEqual(decoded.latitude, 40.8279, accuracy: 0.000_001)
        XCTAssertEqual(decoded.longitude, 14.1893, accuracy: 0.000_001)
    }

    func testWatchTargetContainsNoLiveDataClient() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let watchFiles = try swiftFiles(in: root.appendingPathComponent("WatchApp"))
            + [root.appendingPathComponent("Sources/Watch/WatchPayloads.swift")]

        let forbidden = ["BusOne", "proxy.busone", "ANMRealtimeClient", "gtfs-rt", "URLSession"]
        XCTAssertFalse(watchFiles.isEmpty)
        for file in watchFiles {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in forbidden {
                XCTAssertFalse(
                    source.contains(token),
                    "\(file.lastPathComponent) must not reference \(token)"
                )
            }
        }
    }

    private func swiftFiles(in directory: URL) throws -> [URL] {
        let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        )
        var files: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "swift" {
                files.append(url)
            }
        }
        return files
    }
}
