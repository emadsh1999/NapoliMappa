import Testing
import Foundation
@testable import HowToGo

/// Guards the shipped App Store privacy manifest: the app writes its own
/// UserDefaults (including App Group defaults) and declares no tracking or
/// collected data. `docs/PRIVACY.md` describes the same flow.
@Suite("Privacy manifest")
struct PrivacyManifestTests {
    private func manifest() throws -> [String: Any] {
        let url = try #require(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "PrivacyInfo.xcprivacy should be copied into the app bundle"
        )
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: Any])
    }

    @Test("App manifest declares no tracking and no collected data")
    func declaresNoTrackingOrCollection() throws {
        let manifest = try manifest()
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        let domains = try #require(manifest["NSPrivacyTrackingDomains"] as? [Any])
        #expect(domains.isEmpty)
        let collected = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [Any])
        #expect(collected.isEmpty)
    }

    @Test("App manifest declares UserDefaults required reasons CA92.1 and 1C8F.1")
    func declaresUserDefaultsReasons() throws {
        let manifest = try manifest()
        let accessed = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let userDefaults = try #require(
            accessed.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults" }
        )
        let reasons = try #require(userDefaults["NSPrivacyAccessedAPITypeReasons"] as? [String])
        #expect(Set(reasons) == ["CA92.1", "1C8F.1"])
    }
}
