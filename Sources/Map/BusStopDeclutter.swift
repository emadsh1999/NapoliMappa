import Foundation
import MapKit

/// Pure zoom-level policy for how many numbered bus stops to draw.
///
/// Never shrinks a badge: decluttering only hides whole markers so each
/// visible marker keeps its full minimum size at any zoom.
enum BusStopDeclutter: Sendable, Equatable {
    case low
    case medium
    case high

    /// The minimum span (latitudinal delta) at which each tier applies.
    var spanThreshold: Double {
        switch self {
        case .low: return 0.06    // city level: sparse
        case .medium: return 0.02 // street level: denser
        case .high: return 0.0    // close up: every stop
        }
    }

    /// True when this stop number should be drawn at the current tier.
    ///
    /// Boarding and alighting always show, as do the first and last stop of
    /// the direction. Between them, low keeps about every fifth, medium every
    /// second, and high shows every stop.
    func shouldShow(
        position: Int,
        total: Int,
        isBoarding: Bool,
        isAlighting: Bool
    ) -> Bool {
        if isBoarding || isAlighting { return true }
        if position == 1 || position == total { return true }
        switch self {
        case .low:
            return position % 5 == 0
        case .medium:
            return position % 2 == 0
        case .high:
            return true
        }
    }

    /// MapKit display priority so the map can drop colliding low-priority
    /// markers without removing the ones the rider needs.
    func displayPriority(isSelected: Bool, role: StopRole) -> MKFeatureDisplayPriority {
        if isSelected { return .required }
        switch role {
        case .boarding, .alighting: return .defaultHigh
        case .inSegment: return .defaultHigh
        case .outside: return .defaultLow
        case .none: return .defaultLow
        }
    }
}

/// Numbered stop presentation computed from a direction's ordered stop list.
///
/// A loop stop appearing twice (e.g. positions 3 and 17) keeps both numbers
/// on one marker as "3 · 17".
struct BusStopNumbering: Equatable {
    /// Position number(s) for this stop. Multiple entries mean a loop stop.
    let numbers: [Int]
    /// The position label shown on the badge: "3", "17", or "3 · 17".
    var label: String {
        numbers.map(String.init).joined(separator: " · ")
    }
    /// True when this stop is the first stop of the direction.
    let isFirst: Bool
    /// True when this stop is the last stop of the direction.
    let isLast: Bool

    /// Builds the numbering for every stop of one direction.
    static func numbering(
        for stopIndices: [Int],
        boardingStopIndex: Int?,
        alightingStopIndex: Int?
    ) -> [Int: BusStopNumbering] {
        var result: [Int: BusStopNumbering] = [:]
        var positionsByStop: [Int: [Int]] = [:]
        for (position, stopIndex) in stopIndices.enumerated() {
            positionsByStop[stopIndex, default: []].append(position + 1)
        }
        for stopIndex in stopIndices {
            guard let positions = positionsByStop[stopIndex] else { continue }
            result[stopIndex] = BusStopNumbering(
                numbers: positions,
                isFirst: positions.contains(1),
                isLast: positions.contains(stopIndices.count)
            )
        }
        // Apply boarding/alighting emphasis outside the loop so a looped
        // boarding/alighting stop is correctly flagged even when it also
        // appears mid-direction.
        if let boarding = boardingStopIndex {
            result[boarding] = result[boarding].map {
                BusStopNumbering(
                    numbers: $0.numbers,
                    isFirst: $0.isFirst,
                    isLast: $0.isLast
                )
            }
        }
        return result
    }
}
