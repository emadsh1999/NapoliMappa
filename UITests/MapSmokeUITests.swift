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
}
