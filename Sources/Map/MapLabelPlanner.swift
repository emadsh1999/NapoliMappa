import Foundation
import CoreGraphics

/// Pure screen-space label collision solver for station and bus-stop labels.
/// Candidates are placed from highest priority to lowest; the first label
/// keeps its place, colliding lower-priority labels are hidden, and two labels
/// with the same normalised station name never both appear.
struct MapLabelCandidate: Equatable, Sendable {
    let id: String
    let text: String
    let priority: Int
    let rect: CGRect
}

enum MapLabelPlanner {
    static func normalizedText(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
            .joined(separator: " ")
    }

    /// Returns the ids that should be drawn, in deterministic priority order.
    static func visibleLabelIDs(from candidates: [MapLabelCandidate]) -> Set<String> {
        let ordered = candidates.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.id < rhs.id
        }
        var acceptedIDs = Set<String>()
        var acceptedRects: [CGRect] = []
        var acceptedTexts = Set<String>()

        for candidate in ordered {
            let normalized = normalizedText(candidate.text)
            guard !normalized.isEmpty else { continue }
            // One label per station name: MapKit can otherwise draw the same
            // name twice when two rail groups share a stop name nearby.
            guard acceptedTexts.insert(normalized).inserted else { continue }
            let padded = candidate.rect.insetBy(dx: -4, dy: -2)
            guard !acceptedRects.contains(where: { $0.intersects(padded) }) else { continue }
            acceptedIDs.insert(candidate.id)
            acceptedRects.append(candidate.rect)
        }
        return acceptedIDs
    }
}
