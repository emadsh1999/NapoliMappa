import XCTest

/// Round 11 UI coverage: transit lines are drawn only on demand, station and
/// bus-stop badges, and the stop timing callout.
@MainActor
final class Round11UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ environment: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        app.launchEnvironment["DEMO_RESET_MAP_CONTROLS"] = "1"
        for (key, value) in environment {
            app.launchEnvironment[key] = value
        }
        app.launch()
        return app
    }

    private func statusElement(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["map-debug-status"].firstMatch
    }

    @discardableResult
    private func waitForStatus(
        _ element: XCUIElement,
        timeout: TimeInterval = 20,
        matching predicate: (String) -> Bool
    ) -> String {
        let deadline = Date().addingTimeInterval(timeout)
        var last = ""
        while Date() < deadline {
            if element.exists {
                last = element.label
                if predicate(last) { return last }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("map status did not match in time; last status: \(last)")
        return last
    }

    private func statusValue(_ key: String, in status: String) -> String? {
        status.split(separator: " ").first { $0.hasPrefix("\(key)=") }
            .map { String($0.dropFirst(key.count + 1)) }
    }

    func testIdleMapDrawsNoTransitLineUntilALineIsChosen() {
        let app = launch([
            "DEMO_UI_STATUS": "1",
            "DEMO_RESET_SAVED_PLACES": "1",
            "DEMO_RESET_RECENTS": "1"
        ])
        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        let idle = waitForStatus(status) { self.statusValue("overlays", in: $0) != nil }
        XCTAssertEqual(
            statusValue("overlays", in: idle),
            "0",
            "idle launch must not draw any transit line polyline"
        )

        let browse = app.buttons["Browse bus lines"].firstMatch
        if !browse.waitForExistence(timeout: 8) || !browse.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()

        let pickerSearch = app.searchFields["Line or destination"].firstMatch
        let fallbackSearch = app.textFields["Line or destination"].firstMatch
        XCTAssertTrue(
            pickerSearch.waitForExistence(timeout: 10) || fallbackSearch.waitForExistence(timeout: 5),
            "the line picker should expose its search field"
        )
        let searchField = pickerSearch.exists ? pickerSearch : fallbackSearch
        searchField.tap()
        searchField.typeText("151")
        let lineCell = app.cells.containing(.staticText, identifier: "151").firstMatch
        XCTAssertTrue(lineCell.waitForExistence(timeout: 10), "line 151 should be listed")
        lineCell.tap()

        let track = app.buttons["Track this line"].firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: 10))
        track.tap()

        let withLine = waitForStatus(status, timeout: 15) {
            (Int(self.statusValue("overlays", in: $0) ?? "0") ?? 0) > 0
        }
        XCTAssertGreaterThan(
            Int(statusValue("overlays", in: withLine) ?? "0") ?? 0,
            0,
            "choosing a line should draw its overlay on demand"
        )
        let withStops = waitForStatus(status, timeout: 15) {
            (Int(self.statusValue("busStops", in: $0) ?? "0") ?? 0) > 0
        }
        XCTAssertGreaterThan(
            Int(statusValue("busStops", in: withStops) ?? "0") ?? 0,
            0,
            "choosing a line should draw every stop on that line"
        )
    }

    func testStationSymbolsAppearWhenZoomedIn() {
        let app = launch([
            "DEMO_UI_STATUS": "1",
            "DEMO_RESET_SAVED_PLACES": "1",
            "DEMO_RESET_RECENTS": "1"
        ])
        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20))

        // At launch the map spans the whole city; rail stations are filtered by
        // zoom importance. Zoom into the Garibaldi area so station badges and
        // their symbols render.
        let map = app.descendants(matching: .any)["map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 20))
        map.pinch(withScale: 3, velocity: 1)

        let zoomed = waitForStatus(status, timeout: 15) {
            (Int(self.statusValue("stations", in: $0) ?? "0") ?? 0) > 0
        }
        XCTAssertGreaterThan(
            Int(statusValue("stations", in: zoomed) ?? "0") ?? 0,
            0,
            "zooming in should reveal station badges"
        )
    }
}
