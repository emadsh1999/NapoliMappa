import Foundation
import Observation

/// UI state for the floating map controls: the 2D/3D toggle and the layer
/// menu. Both choices persist across launches in the app's own defaults.
@MainActor
@Observable
final class MapControlsModel {
    private let defaults: UserDefaults
    private(set) var is3D: Bool

    var style: MapLayerOption {
        didSet {
            guard style != oldValue,
                  defaults.string(forKey: StorageKey.mapStyle) != style.rawValue else { return }
            defaults.set(style.rawValue, forKey: StorageKey.mapStyle)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.is3D = defaults.bool(forKey: StorageKey.mapIs3D)
        let rawStyle = defaults.string(forKey: StorageKey.mapStyle) ?? ""
        self.style = MapLayerOption(rawValue: rawStyle) ?? .standard
    }

    /// Label inside the round toggle: the mode tapping it will switch to
    /// ("3D" while the map is flat, "2D" while it is pitched).
    var modeTitle: String {
        is3D ? String(localized: "2D") : String(localized: "3D")
    }

    /// Accessibility label describing what tapping the toggle will do.
    var modeToggleAccessibilityLabel: String {
        is3D
            ? String(localized: "Switch to 2D map")
            : String(localized: "Switch to 3D map")
    }

    func toggle3D() {
        set3D(!is3D)
    }

    func set3D(_ value: Bool) {
        guard is3D != value else { return }
        is3D = value
        defaults.set(value, forKey: StorageKey.mapIs3D)
    }
}
