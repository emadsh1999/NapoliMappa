import XCTest
@testable import NapoliMappa

final class TransitFreshnessTests: XCTestCase {
    private let calendar = TransitClock.calendar

    func testBundleInsideThirtyDaysIsCurrent() {
        let freshness = TransitFreshness(
            generated: date(2026, 12, 1),
            serviceEnd: date(2026, 12, 31),
            now: date(2026, 12, 14),
            calendar: calendar
        )
        XCTAssertEqual(freshness.state, .current)
        XCTAssertNil(freshness.message)
    }

    func testBundleOlderThanThirtyDaysShowsAge() {
        let freshness = TransitFreshness(
            generated: date(2026, 10, 1),
            serviceEnd: date(2026, 12, 31),
            now: date(2026, 12, 14),
            calendar: calendar
        )
        XCTAssertEqual(freshness.state, .stale(days: 74))
        XCTAssertEqual(
            freshness.message,
            "Transit data is 74 days old — times may have changed."
        )
    }

    func testBundleAfterServiceEndIsExpired() {
        let freshness = TransitFreshness(
            generated: date(2026, 12, 1),
            serviceEnd: date(2026, 12, 31),
            now: date(2027, 1, 1),
            calendar: calendar
        )
        guard case .expired(let end) = freshness.state else {
            return XCTFail("expected an expired bundle, got \(freshness.state)")
        }
        XCTAssertEqual(calendar.component(.day, from: end), 31)
        XCTAssertEqual(calendar.component(.month, from: end), 12)
        XCTAssertNotNil(freshness.message)
    }

    func testLastServiceDayIsStillValid() {
        let freshness = TransitFreshness(
            generated: date(2026, 12, 1),
            serviceEnd: date(2026, 12, 31),
            now: date(2026, 12, 31),
            calendar: calendar
        )
        XCTAssertEqual(freshness.state, .current)
    }

    func testMissingGeneratedDateIsUnknown() {
        let freshness = TransitFreshness(
            generated: nil,
            serviceEnd: nil,
            now: date(2026, 12, 14),
            calendar: calendar
        )
        XCTAssertEqual(freshness.state, .unknown)
        XCTAssertNotNil(freshness.message)
    }

    // MARK: - Italian public holidays

    func testNationalHolidaysUseSundayProfile() {
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 12, 8)), 4)   // Immacolata, Tuesday
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 12, 25)), 4)  // Natale, Friday
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 12, 26)), 4)  // Santo Stefano, Saturday
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 8, 15)), 4)   // Ferragosto, Saturday
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 1, 6)), 4)    // Epifania, Tuesday
    }

    func testEasterHolidaysUseSundayProfile() {
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 4, 5)), 4)   // Pasqua
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 4, 6)), 4)   // Lunedì dell'Angelo
        XCTAssertEqual(TransitClock.easterSunday(year: 2026).map { dayString($0) }, "2026-04-05")
        XCTAssertEqual(TransitClock.easterSunday(year: 2025).map { dayString($0) }, "2025-04-20")
        XCTAssertEqual(TransitClock.easterSunday(year: 2024).map { dayString($0) }, "2024-03-31")
    }

    func testOrdinaryWeekdaysAndWeekendsKeepTheirProfile() {
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 12, 14)), 1) // Monday
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 12, 19)), 2) // Saturday
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 12, 20)), 4) // Sunday
        XCTAssertEqual(TransitClock.dayMask(for: date(2026, 4, 7)), 1)  // Tuesday after Easter
    }

    // MARK: - Helpers

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components)!
    }

    private func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
