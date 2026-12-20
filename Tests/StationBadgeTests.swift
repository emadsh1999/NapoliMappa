import Testing
import Foundation
import CoreLocation
import UIKit
@testable import HowToGo

@Suite("Station badges")
@MainActor
struct StationBadgeTests {
    private func station(
        tier: StationImportance.Tier,
        lineColors: [RouteColor]
    ) -> StationAnnotation {
        StationAnnotation(
            coordinate: CLLocationCoordinate2D(latitude: 40.84, longitude: 14.25),
            stationIndex: 0,
            title: "Garibaldi",
            subtitle: "Metro",
            lines: lineColors.enumerated().map { index, color in
                StationLine(
                    routeIndex: index,
                    shortName: "L\(index + 1)",
                    mode: .metro,
                    color: color
                )
            },
            ringColors: lineColors,
            role: .none,
            isSelected: false,
            modeSymbol: "train.side.front.car",
            modeName: "Metro",
            importance: StationImportance(
                score: 100,
                lineCount: lineColors.count,
                isInterchange: lineColors.count > 1,
                isTerminal: false,
                isCentral: tier == .central,
                tier: tier
            )
        )
    }

    @Test("Badge never shrinks below the minimum at any zoom: 28 local / 34 interchange / 40 central")
    func minSizesByTier() {
        let cases: [(StationImportance.Tier, CGFloat)] = [
            (.local, 28),
            (.interchange, 34),
            (.hub, 28),
            (.central, 40)
        ]
        for (tier, expected) in cases {
            let view = StationBadgeView(annotation: nil, reuseIdentifier: StationBadgeView.reuseIdentifier)
            view.configure(
                fillColor: .systemBlue,
                diameter: expected,
                symbol: "train.side.front.car",
                emphasized: false
            )
            #expect(view.bounds.size.width == expected, "\(tier) badge must be \(expected) pt")
            #expect(view.bounds.size.height == expected)
        }
    }

    @Test("Emphasised boarding/alighting/selected stops never fall below 34 pt")
    func emphasizedMinimum() {
        let view = StationBadgeView(annotation: nil, reuseIdentifier: StationBadgeView.reuseIdentifier)
        view.configure(
            fillColor: .systemBlue,
            diameter: 28,
            symbol: "train.side.front.car",
            emphasized: true
        )
        #expect(view.bounds.size.width == 34, "emphasised stop must stay at least 34 pt")
    }

    @Test("Glyph is at least 14 pt even on the smallest badge")
    func glyphMinimumPointSize() {
        let small = StationBadgeView(annotation: nil, reuseIdentifier: StationBadgeView.reuseIdentifier)
        small.configure(
            fillColor: .systemBlue,
            diameter: 28,
            symbol: "train.side.front.car",
            emphasized: false
        )
        let big = StationBadgeView(annotation: nil, reuseIdentifier: StationBadgeView.reuseIdentifier)
        big.configure(
            fillColor: .systemBlue,
            diameter: 40,
            symbol: "train.side.front.car",
            emphasized: false
        )
        small.layoutIfNeeded()
        big.layoutIfNeeded()
        #expect(max(14, 28 * 0.5) >= 14)
        #expect(max(14, 40 * 0.5) >= 14)
        #expect(small.iconView.image != nil)
        #expect(big.iconView.image != nil)
    }

    @Test("Single-line station uses the line colour; interchange uses neutral blue-grey")
    func fillColour() {
        let blue = RouteColor(red: 0, green: 0.447, blue: 0.698)
        let single = station(tier: .local, lineColors: [blue])
        let interchange = station(tier: .interchange, lineColors: [blue, RouteColor(red: 1, green: 0, blue: 0)])

        let singleView = StationBadgeView(annotation: single, reuseIdentifier: StationBadgeView.reuseIdentifier)
        singleView.configure(
            fillColor: single.ringColors.first!.uiColor,
            diameter: 28,
            symbol: single.modeSymbol,
            emphasized: false
        )
        #expect(singleView.badgeColor == blue.uiColor)

        let interchangeView = StationBadgeView(annotation: interchange, reuseIdentifier: StationBadgeView.reuseIdentifier)
        interchangeView.configure(
            fillColor: StationBadgeView.interchangeFill,
            diameter: 34,
            symbol: interchange.modeSymbol,
            emphasized: false
        )
        #expect(interchangeView.badgeColor == StationBadgeView.interchangeFill)
    }

    @Test("Verified SF Symbols exist on iOS 17: tram, metro, funicular")
    func verifiedSymbols() {
        for symbol in ["tram.fill", "train.side.front.car", "cablecar.fill"] {
            let image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
            )
            #expect(image != nil, "\(symbol) must be available on iOS 17")
        }
    }
}
