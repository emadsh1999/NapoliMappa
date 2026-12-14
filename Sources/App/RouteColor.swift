import SwiftUI
import UIKit

/// One place that decides what colour a transit line is drawn in.
///
/// ANM publishes `FFFFFF` for 116 of the 121 bundled routes, so a naive use of
/// the GTFS colour paints most of the map white. A real, sufficiently dark GTFS
/// colour is used as-is; everything else gets a stable colour from a
/// colour-blind-friendly palette chosen by hashing the route short name. The
/// same helper feeds map overlays, vehicle bubbles, route chips and line lists.
struct RouteColor: Hashable {
    let red: Double
    let green: Double
    let blue: Double

    // Okabe–Ito plus a few darker companions. All twelve stay readable on the
    // light map and are far enough apart for common colour-vision deficiencies.
    static let palette: [RouteColor] = [
        RouteColor(red: 0.000, green: 0.447, blue: 0.698), // #0072B2 blue
        RouteColor(red: 0.835, green: 0.369, blue: 0.000), // #D55E00 vermillion
        RouteColor(red: 0.000, green: 0.620, blue: 0.451), // #009E73 green
        RouteColor(red: 0.800, green: 0.475, blue: 0.655), // #CC79A7 purple
        RouteColor(red: 0.902, green: 0.624, blue: 0.000), // #E69F00 orange
        RouteColor(red: 0.122, green: 0.467, blue: 0.706), // #1F77B4 steel
        RouteColor(red: 0.416, green: 0.239, blue: 0.604), // #6A3D9A violet
        RouteColor(red: 0.694, green: 0.349, blue: 0.157), // #B15928 brown
        RouteColor(red: 0.067, green: 0.467, blue: 0.200), // #117733 forest
        RouteColor(red: 0.533, green: 0.133, blue: 0.333), // #882255 wine
        RouteColor(red: 0.200, green: 0.133, blue: 0.533), // #332288 indigo
        RouteColor(red: 0.400, green: 0.067, blue: 0.000), // #661100 dark red
    ]

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init?(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    var color: Color {
        Color(red: red, green: green, blue: blue)
    }

    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: 1)
    }

    /// WCAG relative luminance, used to reject white and near-white GTFS values.
    var relativeLuminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    var isTooLight: Bool { relativeLuminance > 0.72 }

    /// Resolves the colour for a route. Stable across launches, unlike
    /// `Hashable.hashValue`, which is seeded per process.
    static func forRoute(_ route: TransitRoute?) -> RouteColor {
        guard let route else { return palette[0] }
        if let hex = route.colorHex,
           let published = RouteColor(hex: hex),
           !published.isTooLight {
            return published
        }
        let key = route.shortName.isEmpty ? route.id : route.shortName
        let index = Int(stableHash(key) % UInt32(palette.count))
        return palette[index]
    }

    static func forRouteIndex(_ index: Int?, store: TransitStore) -> RouteColor? {
        guard let index, let route = store.route(at: index) else { return nil }
        return forRoute(route)
    }

    /// FNV-1a — deterministic and cheap enough for the handful of lookups per
    /// screen update.
    private static func stableHash(_ string: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in string.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return hash
    }
}
