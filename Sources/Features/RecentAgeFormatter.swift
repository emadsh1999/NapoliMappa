import Foundation

/// Formats a recent search's age as a short, localised relative phrase such as
/// “7h ago” (English) or “7 h fa” (Italian). The caller passes a reference date
/// captured when the card appears, so the label never runs a live timer.
enum RecentAgeFormatter {
    static func string(
        for date: Date,
        relativeTo reference: Date,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(for: date, relativeTo: reference)
    }
}
