import Foundation

/// Pure importance score for a rail-like station. The score drives both the
/// zoom-dependent visibility and label collision priority, so a station that
/// matters at city level also wins a label collision at street level.
struct StationImportance: Equatable, Sendable {
    enum Tier: Int, Equatable, Comparable, Sendable, CaseIterable {
        case local = 0
        case interchange = 1
        case hub = 2
        case central = 3

        static func < (lhs: Tier, rhs: Tier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        var title: String {
            switch self {
            case .local: return String(localized: "Local stop")
            case .interchange: return String(localized: "Interchange")
            case .hub: return String(localized: "Main station")
            case .central: return String(localized: "Central station")
            }
        }
    }

    let score: Int
    let lineCount: Int
    let isInterchange: Bool
    let isTerminal: Bool
    let isCentral: Bool
    let tier: Tier
}

/// Incremental zoom-to-minimum-score table. Each row is a latitudinal span
/// (degrees) at or above which that minimum score applies. Rows are ordered
/// from the widest view to the closest so the first matching row wins.
struct StationZoomRule: Equatable, Sendable {
    let latitudeDelta: Double
    let minimumScore: Int
}

enum StationImportancePolicy {
    /// Official-feeling weights for the bundled Naples rail-like services.
    /// Trams are deliberately lighter than metro/rail because three tram
    /// numbers often share one physical stop.
    static func lineWeight(_ mode: TransitMode) -> Int {
        switch mode {
        case .metro: return 50
        case .rail: return 35
        case .funicular: return 30
        case .tram: return 8
        case .bus, .trolleybus, .ferry: return 0
        }
    }

    static let interchangeBonus = 50
    static let threeLineBonus = 15
    static let terminalBonus = 30
    static let centralBonus = 80

    /// Names that identify Naples' central stations in the bundled feed. The
    /// central bonus only applies to rail/metro/funicular stations, never to
    /// a tram stop that happens to mention Garibaldi.
    static let centralNameFragments: [String] = [
        "GARIBALDI",
        "CENTRALE",
        "MUNICIPIO",
        "MONTESANTO",
        "VANVITELLI",
        "DANTE",
        "MUSEO",
        "PISCINOLA",
        "PORTA NOLANA",
        "PIAZZA CAVOUR",
        "PIAZZA AMEDEO",
        "MERGELLINA",
        "MOSTRA"
    ]

    static func isCentral(names: [String], modes: Set<TransitMode>) -> Bool {
        guard modes.contains(.metro) || modes.contains(.rail) || modes.contains(.funicular) else {
            return false
        }
        let normalized = names.map { $0.uppercased() }
        return normalized.contains { name in
            centralNameFragments.contains { name.contains($0) }
        }
    }

    /// Zoom table used by `TransitMapView`. City level keeps main stations
    /// (2+ lines, terminals, central hubs); medium zoom adds metro/rail/
    /// funicular; street level adds every rail-like stop including trams.
    static let zoomTable: [StationZoomRule] = [
        StationZoomRule(latitudeDelta: 0.20, minimumScore: 240),
        StationZoomRule(latitudeDelta: 0.07, minimumScore: 130),
        StationZoomRule(latitudeDelta: 0.025, minimumScore: 50),
        StationZoomRule(latitudeDelta: 0.012, minimumScore: 30),
        StationZoomRule(latitudeDelta: 0.0, minimumScore: 0)
    ]

    static func minimumScore(forLatitudinalDelta delta: Double) -> Int {
        for rule in zoomTable where delta >= rule.latitudeDelta {
            return rule.minimumScore
        }
        return zoomTable.last?.minimumScore ?? 0
    }

    static func isVisible(score: Int, latitudinalDelta: Double) -> Bool {
        score >= minimumScore(forLatitudinalDelta: latitudinalDelta)
    }

    static func importance(
        lines: [StationLine],
        isTerminal: Bool,
        isCentral: Bool
    ) -> StationImportance {
        let lineCount = lines.count
        var score = lines.reduce(0) { $0 + lineWeight($1.mode) }
        if lineCount >= 2 { score += interchangeBonus }
        if lineCount >= 3 { score += threeLineBonus }
        if isTerminal { score += terminalBonus }
        if isCentral { score += centralBonus }

        let tier: StationImportance.Tier
        if isCentral {
            tier = .central
        } else if lineCount >= 2 {
            tier = .interchange
        } else if isTerminal {
            tier = .hub
        } else {
            tier = .local
        }
        return StationImportance(
            score: score,
            lineCount: lineCount,
            isInterchange: lineCount >= 2,
            isTerminal: isTerminal,
            isCentral: isCentral,
            tier: tier
        )
    }
}
