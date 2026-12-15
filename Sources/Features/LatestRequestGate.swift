import Foundation

/// A tiny main-actor generation gate for work that can finish out of order.
/// Starting a new request invalidates every earlier token, so a slow result can
/// check `isCurrent` before touching UI state and must discard itself.
@MainActor
final class LatestRequestGate {
    private var current = UUID()

    func begin() -> UUID {
        current = UUID()
        return current
    }

    func isCurrent(_ token: UUID) -> Bool {
        token == current
    }
}
