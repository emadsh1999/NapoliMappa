import UIKit

/// Gentle, optional haptics for actual navigation transitions. Pure state
/// changes happen once per transition, so each event produces at most one tap.
/// No spoken audio is ever produced.
@MainActor
enum TripHaptics {
    static func play(_ event: TripNavigationEvent) {
        guard !isHapticsDisabled else { return }
        switch event {
        case .reachedStop, .boarded, .alighted, .backOnRoute:
            let generator = UIImpactFeedbackGenerator(style: .soft)
            generator.prepare()
            generator.impactOccurred(intensity: 0.7)
        case .getOffAtNextStop, .missedBus, .offRoute:
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            generator.notificationOccurred(.warning)
        case .arrived:
            let generator = UINotificationFeedbackGenerator()
            generator.prepare()
            generator.notificationOccurred(.success)
        }
    }

    private static var isHapticsDisabled: Bool {
        ProcessInfo.processInfo.environment["DEMO_DISABLE_HAPTICS"] == "1"
    }
}
