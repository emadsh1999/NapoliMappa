import Foundation

/// Every threshold and blend constant used by personalisation lives here so the
/// rule layer and the learner cannot quietly disagree. Steps 2-4 extend this
/// type; Step 1 only needs the learning display threshold.
struct PersonalisationPolicy {
    /// Show “Learning your preferences: N trips” until this many real decisions.
    static let learningDisplayThreshold = 20
}
