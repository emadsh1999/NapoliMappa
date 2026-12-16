import Foundation

/// How a saved place gets its display name. Skip and an empty field both keep
/// the place's own name or address, never a blank label.
enum SavedPlaceName {
    static let maximumLength = 40

    /// Chip labels offered in the naming sheet, localised for the rider.
    static var suggestions: [String] {
        [String(localized: "Home"), String(localized: "Work"), String(localized: "Uni")]
    }

    static func fallback(placeName: String, addressLine: String?) -> String {
        let name = placeName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            return limit(name)
        }
        let address = addressLine?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !address.isEmpty {
            return limit(address)
        }
        return String(localized: "Saved place")
    }

    /// Empty or whitespace-only input uses `fallback`. The result is trimmed
    /// and cut to `maximumLength`.
    static func resolved(entered: String, fallback: String) -> String {
        let trimmed = entered.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return self.fallback(placeName: fallback, addressLine: nil)
        }
        return limit(trimmed)
    }

    private static func limit(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maximumLength else { return trimmed }
        let end = trimmed.index(trimmed.startIndex, offsetBy: maximumLength)
        return String(trimmed[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A delete that has been asked for and is waiting on the confirmation dialog.
struct SavedPlaceRemoval: Equatable {
    let ids: [String]
    let title: String

    static func make(ids: [String], places: [SavedPlace]) -> SavedPlaceRemoval? {
        var seen = Set<String>()
        let unique = ids.filter { id in
            seen.insert(id).inserted && places.contains { $0.id == id }
        }
        guard !unique.isEmpty else { return nil }

        let title: String
        if unique.count == 1, let place = places.first(where: { $0.id == unique[0] }) {
            title = String(localized: "Remove \(place.name) from saved places?")
        } else {
            title = String(localized: "Remove \(unique.count) places?")
        }
        return SavedPlaceRemoval(ids: unique, title: title)
    }
}
