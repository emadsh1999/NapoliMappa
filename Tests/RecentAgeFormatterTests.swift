import Testing
import Foundation
@testable import HowToGo

@Suite("Recent search age formatting")
struct RecentAgeFormatterTests {
    @Test("Ages are abbreviated and locale-aware rather than live relative timers")
    func abbreviatedLocaleAware() {
        let reference = Date(timeIntervalSince1970: 1_700_000_000 + 7 * 3600)
        let sevenHoursAgo = reference.addingTimeInterval(-7 * 3600)
        let english = RecentAgeFormatter.string(
            for: sevenHoursAgo,
            relativeTo: reference,
            locale: Locale(identifier: "en_US")
        )
        #expect(english == "7h ago")

        let italian = RecentAgeFormatter.string(
            for: sevenHoursAgo,
            relativeTo: reference,
            locale: Locale(identifier: "it_IT")
        )
        #expect(italian != english)
        #expect(italian.contains("7"))
        #expect(italian.localizedCaseInsensitiveContains("h"))
        #expect(!italian.contains("ago"))

        let twoDaysAgo = RecentAgeFormatter.string(
            for: reference.addingTimeInterval(-2 * 86_400),
            relativeTo: reference,
            locale: Locale(identifier: "en_US")
        )
        #expect(twoDaysAgo == "2d ago")
    }
}
