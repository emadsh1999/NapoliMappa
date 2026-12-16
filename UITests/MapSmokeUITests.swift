import XCTest

/// One launch-level check that the app reaches its main screen. The unit tests
/// cover behaviour; this test only guards the wiring between the app target,
/// its accessibility identifiers and the UI-test runner.
@MainActor
final class MapSmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLaunchShowsTheMapAndSingleSearchCard() {
        let app = XCUIApplication()
        // Keep the simulator away from the location permission dialog; the
        // app then uses its documented Piazza Dante demo coordinate.
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        app.launch()

        let map = app.descendants(matching: .any)["map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 20), "the map should fill the main screen")
        let searchField = app.textFields["Search places or addresses"].firstMatch
        XCTAssertTrue(
            searchField.waitForExistence(timeout: 10),
            "the single search card should be reachable from the main screen"
        )
        XCTAssertEqual(
            app.textFields.matching(identifier: "Search places or addresses").count,
            1,
            "there should only be one search control"
        )
    }

    func testSaveWithSkipThenDeleteConfirmation() {
        let app = XCUIApplication()
        app.launchEnvironment["SKIP_LOCATION"] = "1"
        // Start from an empty saved-place list so the naming sheet is shown.
        app.launchEnvironment["DEMO_RESET_SAVED_PLACES"] = "1"
        app.launch()

        let searchField = app.textFields["Search places or addresses"].firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 20))
        searchField.tap()
        searchField.typeText("Dante")

        let saveSuggestion = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Save DANTE'"))
            .firstMatch
        XCTAssertTrue(saveSuggestion.waitForExistence(timeout: 10))
        saveSuggestion.tap()

        let skip = app.buttons["Skip"].firstMatch
        XCTAssertTrue(skip.waitForExistence(timeout: 10), "saving should offer the optional name sheet")
        skip.tap()

        let removeSaved = app.buttons["Remove saved place"].firstMatch
        XCTAssertTrue(removeSaved.waitForExistence(timeout: 10), "skipping should save the place with its default name")
        removeSaved.tap()

        let confirmation = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS 'from saved places?'"))
            .firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10), "deleting a saved place should ask first")
        let remove = app.buttons["Remove"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()

        let savePlace = app.buttons["Save place"].firstMatch
        XCTAssertTrue(savePlace.waitForExistence(timeout: 10), "confirming should remove the saved place")
    }
}
