import XCTest
@testable import HowToGo

/// Audits the checked-in Live Activity wiring so a missing Info.plist key,
/// entitlement or target source fails the suite instead of only prompting at
/// runtime on a device.
final class LiveActivityWiringTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testAppInfoPlistDeclaresLiveActivitiesWithoutFrequentPushes() throws {
        let plist = try propertyList(at: "Support/Info.plist")
        XCTAssertEqual(plist["NSSupportsLiveActivities"] as? Bool, true)
        XCTAssertEqual(plist["NSSupportsLiveActivitiesFrequentUpdates"] as? Bool, false)
        XCTAssertEqual(plist["CFBundleDisplayName"] as? String, "HowToGo")

        let urlTypes = try XCTUnwrap(plist["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        XCTAssertTrue(schemes.contains("howtogo"))
    }

    func testWidgetInfoPlistIsAWidgetKitExtension() throws {
        let plist = try propertyList(at: "Support/HowToGoWidgets-Info.plist")
        let extensionKeys = try XCTUnwrap(plist["NSExtension"] as? [String: Any])
        XCTAssertEqual(
            extensionKeys["NSExtensionPointIdentifier"] as? String,
            "com.apple.widgetkit-extension"
        )
    }

    func testAppAndWidgetShareTheAppGroupEntitlement() throws {
        for path in ["Support/HowToGo.entitlements", "Support/HowToGoWidgets.entitlements"] {
            let plist = try propertyList(at: path)
            let groups = try XCTUnwrap(
                plist["com.apple.security.application-groups"] as? [String]
            )
            XCTAssertTrue(groups.contains("group.com.emad.howtogo"), path)
        }
    }

    func testProjectDeclaresMatchingBundleIdsAndWidgetSources() throws {
        let project = try String(
            contentsOf: root.appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        for bundleID in [
            "com.EmadShakerTamrin.HowToGo",
            "com.EmadShakerTamrin.HowToGo.widgets",
            "com.EmadShakerTamrin.HowToGo.watchkitapp",
            "com.EmadShakerTamrin.HowToGo.tests",
        ] {
            XCTAssertTrue(project.contains(bundleID), "missing \(bundleID)")
        }
        XCTAssertTrue(project.contains("DEVELOPMENT_TEAM: CX3KTQP74T"))
        XCTAssertTrue(project.contains("Sources/Models/TripActivityAttributes.swift"))

        let watchInfo = try propertyList(at: "Support/HowToGoWatch-Info.plist")
        XCTAssertEqual(
            watchInfo["WKCompanionAppBundleIdentifier"] as? String,
            "com.EmadShakerTamrin.HowToGo"
        )
    }

    func testWidgetBundleContainsBothWidgets() throws {
        let source = try String(
            contentsOf: root.appendingPathComponent("WidgetExtension/HowToGoWidgets.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("@main"))
        XCTAssertTrue(source.contains("WidgetBundle"))
        XCTAssertTrue(source.contains("HowToGoWidget()"))
        XCTAssertTrue(source.contains("TripLiveActivityWidget()"))
    }

    func testLiveActivityWidgetHasDeepLinkAndParityPresentations() throws {
        let source = try String(
            contentsOf: root.appendingPathComponent("WidgetExtension/TripLiveActivityWidget.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("ActivityConfiguration(for: TripActivityAttributes.self)"))
        XCTAssertTrue(source.contains("widgetURL(TripActivityLink.url)"))
        XCTAssertTrue(source.contains("compactLeading"))
        XCTAssertTrue(source.contains("compactTrailing"))
        XCTAssertTrue(source.contains("minimal"))
        XCTAssertTrue(source.contains("context.isStale"))
        XCTAssertTrue(source.contains("\"SCHEDULED\""))
        XCTAssertTrue(source.contains("\"LIVE\""))
        XCTAssertTrue(source.contains("Updated "))
    }

    func testTimeSensitiveNotificationCapabilityIsDeclared() throws {
        let plist = try propertyList(at: "Support/HowToGo.entitlements")
        XCTAssertEqual(
            plist["com.apple.developer.usernotifications.time-sensitive"] as? Bool,
            true,
            "without this entitlement iOS downgrades arriving alerts from Time Sensitive"
        )
    }

    func testEncryptionExemptionAndVersionsAreDeclared() throws {
        for path in [
            "Support/Info.plist",
            "Support/HowToGoWidgets-Info.plist",
            "Support/HowToGoWatch-Info.plist",
        ] {
            let plist = try propertyList(at: path)
            XCTAssertEqual(plist["ITSAppUsesNonExemptEncryption"] as? Bool, false, path)
            XCTAssertEqual(plist["CFBundleShortVersionString"] as? String, "$(MARKETING_VERSION)", path)
            XCTAssertEqual(plist["CFBundleVersion"] as? String, "$(CURRENT_PROJECT_VERSION)", path)
        }
        let project = try String(
            contentsOf: root.appendingPathComponent("project.yml"),
            encoding: .utf8
        )
        XCTAssertEqual(project.components(separatedBy: "MARKETING_VERSION: \"0.2.0\"").count - 1, 3)
        XCTAssertEqual(project.components(separatedBy: "CURRENT_PROJECT_VERSION: \"2\"").count - 1, 3)
        XCTAssertEqual(project.components(separatedBy: "ITSAppUsesNonExemptEncryption: false").count - 1, 3)
    }

    func testBumpBuildScriptExistsAndTargetsOnlyBuildNumber() throws {
        let scriptURL = root.appendingPathComponent("scripts/bump-build.sh")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: scriptURL.path))
        XCTAssertTrue(script.contains("CURRENT_PROJECT_VERSION"))
        XCTAssertFalse(script.contains("MARKETING_VERSION"))
    }

    private func propertyList(at path: String) throws -> [String: Any] {
        let url = root.appendingPathComponent(path)
        let data = try Data(contentsOf: url)
        let object = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        )
        return try XCTUnwrap(object as? [String: Any])
    }
}
