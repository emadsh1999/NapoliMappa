import XCTest
import Observation
@testable import HowToGo

@MainActor
final class PersonalisationObservationTests: XCTestCase {
    func testChangingSettingsInvalidatesObserversOfTheSettingsSummary() {
        let model = AppModel(preview: true)
        let original = model.personalisationEnabled
        let invalidated = expectation(description: "observation invalidated")

        withObservationTracking {
            _ = model.personalisationEnabled
            _ = model.personalisationDecisionCount
        } onChange: {
            invalidated.fulfill()
        }

        model.setPersonalisationEnabled(!original)
        wait(for: [invalidated], timeout: 1)
        XCTAssertEqual(model.personalisationEnabled, !original)
    }
}
