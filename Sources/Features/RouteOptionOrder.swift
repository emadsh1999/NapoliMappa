import Foundation

/// Keeps already-visible route options in place when prices, walking routes or
/// on-device preferences change in the background. No option is ever dropped.
/// The only permitted move is bringing the top suggestion to index 0 when the
/// caller explicitly allows it (a fresh plan, mode change or pull-to-refresh).
enum RouteOptionOrder {
    static func merge(
        previous: [TransitJourney],
        reranked: [TransitJourney],
        moveSuggestionToTop: Bool = false
    ) -> [TransitJourney] {
        guard !reranked.isEmpty else { return previous }
        guard !previous.isEmpty else { return reranked }

        let latest = Dictionary(
            reranked.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var result = previous.map { latest[$0.id] ?? $0 }
        var seen = Set(result.map(\.id))
        for journey in reranked where !seen.contains(journey.id) {
            result.append(journey)
            seen.insert(journey.id)
        }
        if moveSuggestionToTop,
           let top = reranked.first,
           let index = result.firstIndex(where: { $0.id == top.id }),
           index > 0 {
            let item = result.remove(at: index)
            result.insert(item, at: 0)
        }
        return result
    }

    /// `isRecommended` is only meaningful on the row the rider sees first.
    static func isShownAsSuggested(_ journey: TransitJourney, in list: [TransitJourney]) -> Bool {
        journey.isRecommended && list.first?.id == journey.id
    }
}
