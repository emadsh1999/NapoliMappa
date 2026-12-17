import XCTest

/// Round 7 UI coverage for the gaps left after Round 6: compass reset after
/// device rotation, 2D/3D keeping the map centre, saved-list editing and
/// swipe-to-delete confirmation, recent searches surviving relaunch, and bus
/// stops appearing only after a bus line is chosen.
@MainActor
final class Round7UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Helpers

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
        timeout: TimeInterval = 15,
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

    private func statusDouble(_ key: String, in status: String) -> Double? {
        statusValue(key, in: status).flatMap(Double.init)
    }

    private func center(in status: String) -> (latitude: Double, longitude: Double)? {
        guard let raw = statusValue("center", in: status) else { return nil }
        let parts = raw.split(separator: ",")
        guard parts.count == 2,
              let latitude = Double(parts[0]),
              let longitude = Double(parts[1]) else { return nil }
        return (latitude, longitude)
    }

    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Map camera controls

    func testCompassResetsNorthAfterDeviceRotation() {
        let app = launch(["DEMO_UI_STATUS": "1", "DEMO_MAP_HEADING": "40"])
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20), "map status should be exposed to UI tests")
        let initial = waitForStatus(status) { (self.statusDouble("heading", in: $0) ?? 0) > 20 }
        XCTAssertGreaterThan(statusDouble("heading", in: initial) ?? 0, 20)

        // Rotating the device keeps the app running and its map rotated; the
        // compass must still reset the heading to north afterwards.
        XCUIDevice.shared.orientation = .landscapeLeft
        // MKCompassButton exposes the system "Compass" button label; its
        // heading value comes from MapKit and the reset is checked via status.
        let compass = app.buttons["Compass"].firstMatch
        XCTAssertTrue(compass.waitForExistence(timeout: 10), "compass should be visible while the map is rotated")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        compass.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let reset = waitForStatus(status) { (self.statusDouble("heading", in: $0) ?? 999) < 5 }
        XCTAssertLessThan(statusDouble("heading", in: reset) ?? 999, 5, "tapping the compass should face north")
        XCUIDevice.shared.orientation = .portrait
    }

    func test2D3DToggleKeepsTheMapCentre() {
        let app = launch(["DEMO_UI_STATUS": "1"])
        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        let flat = waitForStatus(status) { (self.statusDouble("pitch", in: $0) ?? -1) < 1 }
        let before = center(in: flat)
        let beforeSpan = statusDouble("span", in: flat)
        XCTAssertNotNil(before)
        XCTAssertNotNil(beforeSpan)

        let toggle = app.buttons["map-mode-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()

        let pitched = waitForStatus(status) { (self.statusDouble("pitch", in: $0) ?? 0) > 55 }
        let after = center(in: pitched)
        let afterSpan = statusDouble("span", in: pitched)
        XCTAssertNotNil(after)
        if let before, let after {
            XCTAssertEqual(after.latitude, before.latitude, accuracy: 0.0005, "toggling 3D should keep the centre")
            XCTAssertEqual(after.longitude, before.longitude, accuracy: 0.0005, "toggling 3D should keep the centre")
        }
        if let beforeSpan, let afterSpan, beforeSpan > 0 {
            XCTAssertEqual(afterSpan, beforeSpan, accuracy: beforeSpan * 0.08, "toggling 3D should keep the zoom")
        }
    }

    // MARK: - Saved list

    func testSavedListShowsEditMode() {
        let app = launch(["DEMO_RESET_SAVED_PLACES": "1", "DEMO_SEED_SAVED_PLACES": "1"])
        let saved = app.buttons["Saved places"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 20))
        saved.tap()

        XCTAssertTrue(app.staticTexts["Dante"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Garibaldi"].waitForExistence(timeout: 10))
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "the saved list should offer Edit mode")
        edit.tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 5), "Edit becomes Done while editing")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        attachScreenshot(of: app, named: "saved-edit-mode")
    }

    func testSavedListSwipeDeleteAsksForConfirmation() {
        let app = launch(["DEMO_RESET_SAVED_PLACES": "1", "DEMO_SEED_SAVED_PLACES": "1"])
        let saved = app.buttons["Saved places"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 20))
        saved.tap()

        XCTAssertTrue(app.staticTexts["Dante"].waitForExistence(timeout: 10))
        let row = app.cells.containing(.staticText, identifier: "Dante").firstMatch
        let target = row.exists ? row : app.staticTexts["Dante"].firstMatch
        target.swipeLeft()

        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "swiping should reveal Delete")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        attachScreenshot(of: app, named: "saved-swipe-delete")
        delete.tap()

        let confirmation = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS 'from saved places?'"))
            .firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10), "deleting should still ask first")
        XCTAssertTrue(app.staticTexts["Dante"].exists, "the place stays until confirmation")
        app.buttons["Remove"].firstMatch.tap()

        XCTAssertTrue(app.staticTexts["Dante"].waitForNonExistence(timeout: 10), "confirming removes the place")
        XCTAssertTrue(app.staticTexts["Garibaldi"].exists)
    }

    // MARK: - Recent searches

    func testRecentSearchSurvivesRelaunch() {
        let app = launch(["DEMO_RESET_RECENTS": "1"])
        let search = app.textFields["Search places or addresses"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("Dante")

        // Match the suggestion row, not the map station annotation behind the
        // sheet (both are buttons whose label starts with DANTE).
        let suggestion = app.buttons
            .matching(NSPredicate(
                format: "label CONTAINS 'DANTE' AND label CONTAINS 'Transit stop' AND NOT (label BEGINSWITH 'Save')"
            ))
            .firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10), "a Dante stop suggestion should appear")
        suggestion.tap()
        XCTAssertTrue(app.buttons["Directions"].firstMatch.waitForExistence(timeout: 10), "choosing a suggestion should open its place card")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        app.terminate()
        let relaunched = XCUIApplication()
        relaunched.launchEnvironment["SKIP_LOCATION"] = "1"
        relaunched.launchEnvironment["DEMO_RESET_MAP_CONTROLS"] = "1"
        relaunched.launchEnvironment["DEMO_RESET_RECENTS"] = "0"
        relaunched.launchEnvironment["DEMO_RESET_SAVED_PLACES"] = "0"
        relaunched.launchEnvironment["DEMO_SEED_SAVED_PLACES"] = "0"
        relaunched.launch()

        XCTAssertTrue(relaunched.textFields["Search places or addresses"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(
            relaunched.staticTexts["Transit stop"].firstMatch.waitForExistence(timeout: 10),
            "the recent stop row should be restored after relaunch"
        )
        XCTAssertTrue(
            relaunched.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Recent'")).firstMatch.exists,
            "the Recent section should be visible after relaunch"
        )
    }

    // MARK: - Bus stops

    func testBusStopsAppearOnlyAfterChoosingABusLine() {
        let app = launch([
            "DEMO_UI_STATUS": "1",
            "DEMO_RESET_SAVED_PLACES": "1",
            "DEMO_RESET_RECENTS": "1"
        ])
        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20))
        let idle = waitForStatus(status) { self.statusValue("busStops", in: $0) != nil }
        XCTAssertEqual(statusValue("busStops", in: idle), "0", "no bus stops should be shown before choosing a bus")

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

        let withBus = waitForStatus(status, timeout: 15) { (Int(self.statusValue("busStops", in: $0) ?? "0") ?? 0) > 0 }
        XCTAssertGreaterThan(Int(statusValue("busStops", in: withBus) ?? "0") ?? 0, 0)
    }
}
