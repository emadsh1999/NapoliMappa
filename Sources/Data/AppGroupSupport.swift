import Foundation
import os

/// One place for the App Group identity, its container lookup and the debug
/// diagnostic shared by the app and the widget extension.
///
/// The widget runs in a separate process and can only see data written to the
/// App Group container. Logging the container URL makes a missing portal-side
/// App Group assignment obvious in Console instead of silently showing empty
/// widgets.
enum AppGroupSupport {
    static let appGroupID = StorageGroup.appGroupID
    private static let logger = Logger(
        subsystem: "com.EmadShakerTamrin.HowToGo",
        category: "AppGroup"
    )

    /// `FileManager` answer for the shared container. Nil means the running
    /// target is not entitled to the App Group (for example a simulator build
    /// without the capability or a profile missing the group).
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    /// Shared defaults for the App Group. Nil when the suite cannot be opened.
    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    /// Logs whether the shared container is reachable for `context`
    /// ("app" / "widget") in debug builds and returns the result.
    @discardableResult
    static func logContainer(context: String) -> Bool {
        let url = containerURL
        #if DEBUG
        if let url {
            logger.debug("App Group container [\(context, privacy: .public)]: \(url.path, privacy: .public)")
        } else {
            logger.error("App Group container [\(context, privacy: .public)] unavailable for \(appGroupID, privacy: .public)")
        }
        #endif
        return url != nil
    }
}
