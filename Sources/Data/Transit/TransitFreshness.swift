import Foundation

/// Answers one question: should the app warn that the bundled timetable may
/// be out of date?
///
/// The feed is refreshed by a scheduled GitHub workflow, so a month-old build
/// is normal until the pull request lands. After 30 days, or once the operator
/// calendar has ended, the map shows a small banner instead of silently using
/// stale times.
struct TransitFreshness: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case current
        case stale(days: Int)
        case expired(end: Date)
        case unknown
    }

    static let staleAfterDays = 30

    let state: State

    init(
        generated: Date?,
        serviceEnd: Date?,
        now: Date = Date(),
        calendar: Calendar = TransitClock.calendar
    ) {
        if let serviceEnd,
           let firstInvalidDay = calendar.date(
               byAdding: .day,
               value: 1,
               to: calendar.startOfDay(for: serviceEnd)
           ),
           now >= firstInvalidDay {
            state = .expired(end: serviceEnd)
            return
        }

        guard let generated else {
            state = .unknown
            return
        }

        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: generated),
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        state = days > Self.staleAfterDays ? .stale(days: days) : .current
    }

    var message: String? {
        switch state {
        case .current:
            return nil
        case .stale(let days):
            return "Transit data is \(days) days old — times may have changed."
        case .expired(let end):
            return "Timetable data ended \(Self.dateFormatter.string(from: end)) — times may be out of date."
        case .unknown:
            return "Transit data date is unknown — check for an update."
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = TransitClock.calendar.timeZone
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()
}
