import XCTest
import CoreLocation

/// Round 8 UI coverage for foreground location while an open place/route card
/// is on screen. Unlike the other suites this one does NOT set SKIP_LOCATION:
/// it drives Core Location through a simulated walk so `LocationProvider`'s
/// foreground `.otherNavigation` mode is exercised end to end.
@MainActor
final class Round8UITests: XCTestCase {
    private let dante = CLLocationCoordinate2D(latitude: 40.8437, longitude: 14.2527)

    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run {
            XCUIDevice.shared.location = XCUILocation(
                location: CLLocation(latitude: dante.latitude, longitude: dante.longitude)
            )
        }
    }

    override func tearDown() async throws {
        await MainActor.run {
            XCUIDevice.shared.location = nil
        }
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func allowLocationIfNeeded() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow While Using App"].firstMatch
        if allow.waitForExistence(timeout: 4) {
            allow.tap()
            return
        }
        let once = springboard.buttons["Allow Once"].firstMatch
        if once.exists { once.tap() }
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

    private func statusDouble(_ key: String, in status: String) -> Double? {
        status.split(separator: " ").first { $0.hasPrefix("\(key)=") }
            .flatMap { Double($0.dropFirst(key.count + 1)) }
    }

    private func userStatus(in status: String) -> (latitude: Double, longitude: Double)? {
        guard let raw = status.split(separator: " ").first(where: { $0.hasPrefix("user=") }) else {
            return nil
        }
        let parts = raw.dropFirst("user=".count).split(separator: ",")
        guard parts.count == 2,
              let latitude = Double(parts[0]),
              let longitude = Double(parts[1]) else { return nil }
        return (latitude, longitude)
    }

    private func walkDistance(in status: String) -> Double? {
        statusDouble("walk", in: status)
    }

    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Route options

    func testTappingARouteOptionKeepsEveryOptionAndSelection() {
        let app = XCUIApplication()
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        app.launchEnvironment["DEMO_TIME"] = "12:00"
        app.launchEnvironment["DEMO_DIRECTIONS"] = "Garibaldi"
        app.launchEnvironment["DEMO_RESET_MAP_CONTROLS"] = "1"
        app.launchEnvironment["DEMO_RESET_SAVED_PLACES"] = "1"
        app.launchEnvironment["DEMO_RESET_RECENTS"] = "1"
        app.launch()

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'route-option-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 25), "transit route options should load")

        // Wait until the list has at least two realised options.
        let deadline = Date().addingTimeInterval(15)
        while rows.count < 2, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        let optionCountBeforeTap = rows.count
        XCTAssertGreaterThanOrEqual(optionCountBeforeTap, 2, "the demo request should offer more than one route")
        let beforeIDs = rows.allElementsBoundByIndex.map(\.identifier)
        XCTAssertFalse(beforeIDs.contains(where: \.isEmpty))

        let last = rows.element(boundBy: optionCountBeforeTap - 1)
        let lastID = last.identifier
        last.tap()

        let selectedDeadline = Date().addingTimeInterval(10)
        while !last.isSelected, Date() < selectedDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(last.isSelected, "the tapped option should stay selected and highlighted")
        for id in beforeIDs {
            XCTAssertTrue(app.buttons[id].exists, "tapping an option must not hide or consume \(id)")
        }
        XCTAssertGreaterThanOrEqual(rows.count, optionCountBeforeTap, "no option should disappear")

        // A second pick moves the selection without removing any option.
        let first = app.buttons[beforeIDs[0]]
        first.tap()
        let firstDeadline = Date().addingTimeInterval(10)
        while !first.isSelected, Date() < firstDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(first.isSelected, "the new pick should become selected")
        XCTAssertFalse(app.buttons[lastID].isSelected, "the previous pick should no longer be selected")
        for id in beforeIDs {
            XCTAssertTrue(app.buttons[id].exists, "a second pick must not hide or consume \(id)")
        }
        attachScreenshot(of: app, named: "route-options-selected")
    }

    // MARK: - Real walking access from a far demo origin

    func testDemoOriginFarFromStopsShowsWalkLegWithMinutesAndStationName() {
        // setUp() parks the simulated location at Dante; move it to the
        // 400–800 m demo origin so the active-scene idle fix cannot snap the
        // rider back before DEMO_ORIGIN is observed.
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(latitude: 40.8410, longitude: 14.2650)
        )
        let app = XCUIApplication()
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        app.launchEnvironment["DEMO_ORIGIN"] = "40.8410,14.2650"
        app.launchEnvironment["DEMO_UI_STATUS"] = "1"
        app.launchEnvironment["DEMO_TIME"] = "12:00"
        app.launchEnvironment["DEMO_DIRECTIONS"] = "Garibaldi"
        app.launchEnvironment["DEMO_RESET_MAP_CONTROLS"] = "1"
        app.launchEnvironment["DEMO_RESET_SAVED_PLACES"] = "1"
        app.launchEnvironment["DEMO_RESET_RECENTS"] = "1"
        app.launch()

        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20), "map status should be exposed")
        let demo = waitForStatus(status) { text in
            guard let user = self.userStatus(in: text) else { return false }
            return abs(user.latitude - 40.8410) < 0.0002
                && abs(user.longitude - 14.2650) < 0.0002
        }
        XCTAssertNotNil(userStatus(in: demo), "DEMO_ORIGIN should place the user away from every nearest stop")

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'route-option-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 25), "transit route options should load from the far origin")
        let deadline = Date().addingTimeInterval(15)
        while rows.count < 2, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTAssertGreaterThanOrEqual(rows.count, 2, "the far origin should still offer more than one route")

        // The selected option opens with a walking leg written as
        // “Walk N min to <stop>” — never a bare straight-line estimate.
        let walkLabel = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH 'Walk ' AND label CONTAINS ' min to '"))
            .firstMatch
        XCTAssertTrue(walkLabel.waitForExistence(timeout: 15), "the itinerary should list Walk N min to the stop")
        let text = walkLabel.label
        let minutes = Int(text.split(separator: " ").dropFirst().first ?? "")
        XCTAssertNotNil(minutes, "the walking leg should state its minutes: \(text)")
        XCTAssertGreaterThanOrEqual(minutes ?? 0, 4, "the 400–800 m demo origin needs a real walk: \(text)")
        attachScreenshot(of: app, named: "far-origin-walk-leg")
    }

    // MARK: - Privacy screen

    func testSettingsOpensPrivacyScreen() {
        let app = XCUIApplication()
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        app.launchEnvironment["DEMO_TIME"] = "12:00"
        app.launch()
        let settings = app.buttons["Settings and personalisation"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()

        let privacyLink = app.descendants(matching: .any)["settings-privacy-link"].firstMatch
        XCTAssertTrue(privacyLink.waitForExistence(timeout: 10), "Settings should link to the Privacy screen")
        privacyLink.tap()

        XCTAssertTrue(app.descendants(matching: .any)["privacy-screen"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.staticTexts
                .matching(NSPredicate(format: "label CONTAINS 'no account, no ads, no tracking'"))
                .firstMatch.exists
        )
        XCTAssertTrue(app.staticTexts["Location"].firstMatch.exists)

        let scroll = app.scrollViews.firstMatch.exists ? app.scrollViews.firstMatch : app
        let whatLeaves = app.staticTexts["What leaves your iPhone"].firstMatch
        for _ in 0..<5 where !whatLeaves.exists {
            scroll.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        XCTAssertTrue(whatLeaves.exists, "the Privacy screen should explain what leaves the iPhone")

        let busOne = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS 'proxy.busone.app'"))
            .firstMatch
        for _ in 0..<5 where !busOne.exists {
            scroll.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        XCTAssertTrue(busOne.exists, "the Privacy screen should name the exact BusOne requests")
        attachScreenshot(of: app, named: "privacy-screen")
    }

    // MARK: - Start trip / navigation card / End trip

    func testStartingATripShowsNavigationCardAndEndingAsksForConfirmation() {
        let app = XCUIApplication()
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        app.launchEnvironment["DEMO_TIME"] = "12:00"
        app.launchEnvironment["DEMO_DIRECTIONS"] = "Garibaldi"
        app.launchEnvironment["DEMO_RESET_MAP_CONTROLS"] = "1"
        app.launchEnvironment["DEMO_RESET_SAVED_PLACES"] = "1"
        app.launchEnvironment["DEMO_RESET_RECENTS"] = "1"
        app.launch()

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'route-option-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 25), "transit route options should load")
        rows.firstMatch.tap()
        let startTrip = app.buttons["route-start-trip"].firstMatch
        XCTAssertTrue(startTrip.waitForExistence(timeout: 15), "the selected route option should offer Start trip")
        startTrip.tap()

        let card = app.descendants(matching: .any)["trip-navigation-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "starting a trip should show the compact navigation card")
        let primary = app.descendants(matching: .any)["trip-nav-primary"].firstMatch
        XCTAssertTrue(primary.waitForExistence(timeout: 10), "the card should show one large current instruction")
        XCTAssertFalse(primary.label.isEmpty, "the primary instruction must not be empty")
        XCTAssertTrue(app.staticTexts["Trip progress"].firstMatch.exists, "the card should show trip progress")
        attachScreenshot(of: app, named: "trip-navigation-card")

        let end = app.buttons["trip-nav-end"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 5), "the navigation card should offer End trip")
        end.tap()
        XCTAssertTrue(app.staticTexts["End this trip?"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts
                .matching(NSPredicate(format: "label CONTAINS 'Navigation and reminders will stop'"))
                .firstMatch.exists
        )
        attachScreenshot(of: app, named: "trip-end-confirmation")
        let keepGoing = app.buttons["Keep going"].firstMatch
        XCTAssertTrue(keepGoing.waitForExistence(timeout: 5), "confirmation should offer Keep going")
        keepGoing.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Keep going must leave navigation running")

        // A second End trip tap really ends it after confirmation.
        end.tap()
        let endAnyway = app.buttons["End anyway"].firstMatch
        XCTAssertTrue(endAnyway.waitForExistence(timeout: 5))
        endAnyway.tap()
        let gone = NSPredicate(format: "exists == false")
        let goneExpectation = XCTNSPredicateExpectation(predicate: gone, object: card)
        XCTAssertEqual(XCTWaiter().wait(for: [goneExpectation], timeout: 10), .completed)
    }

    // MARK: - User marker across a trip

    func testUserMarkerStaysVisibleBeforeDuringAndAfterSimulatedTrip() {
        let app = XCUIApplication()
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        app.launchEnvironment["DEMO_UI_STATUS"] = "1"
        app.launchEnvironment["DEMO_TIME"] = "12:00"
        app.launchEnvironment["DEMO_DIRECTIONS"] = "Garibaldi"
        app.launchEnvironment["DEMO_RESET_MAP_CONTROLS"] = "1"
        app.launchEnvironment["DEMO_RESET_SAVED_PLACES"] = "1"
        app.launchEnvironment["DEMO_RESET_RECENTS"] = "1"
        app.launch()

        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20), "map status should be exposed")
        let marker = app.descendants(matching: .any)["map-user-marker"].firstMatch

        // Before the trip: the person marker is drawn at the user's position.
        let before = waitForStatus(status) { text in
            text.contains(" marker=visible") && text.contains(" follow=off")
        }
        XCTAssertNotNil(userStatus(in: before), "user coordinate should be published before the trip")
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "user marker should be present before the trip")
        XCTAssertEqual(marker.label, "Your location")
        attachScreenshot(of: app, named: "user-marker-before-trip")

        // Start a trip; the marker must remain visible (never hidden while
        // riding) and the camera should follow the user.
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'route-option-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 25), "transit route options should load")
        rows.firstMatch.tap()
        let startTrip = app.buttons["route-start-trip"].firstMatch
        XCTAssertTrue(startTrip.waitForExistence(timeout: 15), "the selected route should offer Start trip")
        startTrip.tap()

        let during = waitForStatus(status) { text in
            text.contains(" marker=visible") && text.contains(" follow=user")
        }
        XCTAssertNotNil(userStatus(in: during), "user coordinate should stay published during the trip")
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "user marker must stay present during the trip")
        XCTAssertEqual(marker.label, "Your location, following trip")
        XCTAssertFalse(marker.label.contains("hidden"), "the marker must never report hidden while riding")
        attachScreenshot(of: app, named: "user-marker-during-trip")

        // The Recenter control is present and active during the trip. Tapping
        // it requests a new camera follow without hiding the marker.
        let recenter = app.buttons["map-recenter-user"].firstMatch
        XCTAssertTrue(recenter.waitForExistence(timeout: 5), "Recenter should be available during the trip")
        XCTAssertTrue(recenter.isEnabled, "Recenter should work while following the user")
        recenter.tap()
        let afterRecenter = waitForStatus(status) { text in
            text.contains(" marker=visible") && text.contains(" follow=user")
        }
        XCTAssertNotNil(userStatus(in: afterRecenter))

        // End the trip: the marker stays visible and follow turns off.
        let end = app.buttons["trip-nav-end"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        end.tap()
        let endAnyway = app.buttons["End anyway"].firstMatch
        XCTAssertTrue(endAnyway.waitForExistence(timeout: 5))
        endAnyway.tap()

        let after = waitForStatus(status, timeout: 15) { text in
            text.contains(" marker=visible") && text.contains(" follow=off")
        }
        XCTAssertNotNil(userStatus(in: after), "user coordinate should stay published after the trip")
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "user marker should remain after the trip")
        XCTAssertEqual(marker.label, "Your location")
        attachScreenshot(of: app, named: "user-marker-after-trip")
    }

    // MARK: - Foreground simulated walk

    func testOpenPlaceCardReceivesSimulatedForegroundWalk() {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .location)
        app.launchEnvironment["DEMO_UI_STATUS"] = "1"
        app.launchEnvironment["DEMO_RESET_MAP_CONTROLS"] = "1"
        app.launchEnvironment["DEMO_RESET_SAVED_PLACES"] = "1"
        app.launchEnvironment["DEMO_RESET_RECENTS"] = "1"
        // Deliberately no SKIP_LOCATION: Core Location is the source here.
        app.launch()
        allowLocationIfNeeded()

        let status = statusElement(in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 20), "map status should be exposed")

        // Open a place card (not a trip). This must switch location to
        // foreground continuous updates while the scene stays active.
        let search = app.textFields["Search places or addresses"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Dante")
        let suggestion = app.buttons
            .matching(NSPredicate(
                format: "label CONTAINS 'DANTE' AND label CONTAINS 'Transit stop' AND NOT (label BEGINSWITH 'Save')"
            ))
            .firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 15), "Dante suggestion should appear")
        suggestion.tap()
        XCTAssertTrue(app.buttons["Directions"].firstMatch.waitForExistence(timeout: 10))

        let start = waitForStatus(status) { text in
            self.walkDistance(in: text) ?? -1 >= 0
        }
        let startWalk = walkDistance(in: start) ?? -1
        let startUser = userStatus(in: start)
        XCTAssertNotNil(startUser, "foreground fix should populate the user dot before the walk")
        if let startUser {
            XCTAssertEqual(startUser.latitude, dante.latitude, accuracy: 0.001)
            XCTAssertEqual(startUser.longitude, dante.longitude, accuracy: 0.001)
        }

        // Simulated walk away from Dante in two steps, without any trip.
        let stepOne = CLLocationCoordinate2D(latitude: 40.8450, longitude: 14.2515)
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(latitude: stepOne.latitude, longitude: stepOne.longitude)
        )
        let afterOne = waitForStatus(status) { text in
            guard let user = self.userStatus(in: text) else { return false }
            return abs(user.latitude - stepOne.latitude) < 0.0008
                && abs(user.longitude - stepOne.longitude) < 0.0008
        }
        let walkOne = walkDistance(in: afterOne) ?? -1
        XCTAssertLessThan(walkOne, startWalk - 100, "walking estimate should shrink as the simulated walk approaches Dante")

        let stepTwo = CLLocationCoordinate2D(latitude: 40.8465, longitude: 14.2506)
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(latitude: stepTwo.latitude, longitude: stepTwo.longitude)
        )
        let afterTwo = waitForStatus(status) { text in
            guard let user = self.userStatus(in: text) else { return false }
            return abs(user.latitude - stepTwo.latitude) < 0.0008
                && abs(user.longitude - stepTwo.longitude) < 0.0008
        }
        let walkTwo = walkDistance(in: afterTwo) ?? -1
        XCTAssertLessThan(walkTwo, walkOne - 80, "second simulated step should refresh the walking distance")

        // Leaving the foreground stops foreground-only updates; returning
        // restores them from the new simulated position.
        XCUIDevice.shared.press(.home)
        let backgroundDeadline = Date().addingTimeInterval(5)
        while app.state != .runningBackground, Date() < backgroundDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertEqual(app.state, .runningBackground, "pressing Home should background the app")
        let stepThree = CLLocationCoordinate2D(latitude: 40.8478, longitude: 14.2499)
        XCUIDevice.shared.location = XCUILocation(
            location: CLLocation(latitude: stepThree.latitude, longitude: stepThree.longitude)
        )
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        app.activate()
        let resumed = waitForStatus(status, timeout: 25) { text in
            guard let user = self.userStatus(in: text) else { return false }
            return abs(user.latitude - stepThree.latitude) < 0.0008
                && abs(user.longitude - stepThree.longitude) < 0.0008
        }
        let walkThree = walkDistance(in: resumed) ?? -1
        XCTAssertLessThan(walkThree, walkTwo - 60, "foreground updates should resume after returning to the app")
    }
}
