import Testing
import Foundation
import CoreLocation
import UIKit
@testable import HowToGo

@Suite("Bus stop numbered badge view")
@MainActor
struct BusStopNumberedViewTests {
    @Test("First/last stops are 34 pt, normal stops minimum 28 pt, never smaller")
    func sizes() {
        let normal = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        normal.configure(
            numberLabel: "5",
            lineColor: .systemBlue,
            diameter: 28,
            kind: .normal,
            isFirst: false,
            isLast: false
        )
        normal.layoutIfNeeded()
        #expect(normal.bounds.size.width == 28, "normal stop minimum 28 pt")
        #expect(normal.bounds.size.height == 28)

        let first = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        first.configure(
            numberLabel: "1",
            lineColor: .systemBlue,
            diameter: 28,
            kind: .normal,
            isFirst: true,
            isLast: false
        )
        first.layoutIfNeeded()
        #expect(first.bounds.size.width == 34, "first stop 34 pt")

        let last = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        last.configure(
            numberLabel: "12",
            lineColor: .systemBlue,
            diameter: 28,
            kind: .normal,
            isFirst: false,
            isLast: true
        )
        last.layoutIfNeeded()
        #expect(last.bounds.size.width == 34, "last stop 34 pt")
    }

    @Test("Normal: white fill + line-colour ring, digits in line colour")
    func normalStyle() {
        let blue = UIColor.systemBlue
        let view = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        view.configure(
            numberLabel: "7",
            lineColor: blue,
            diameter: 28,
            kind: .normal,
            isFirst: false,
            isLast: false
        )
        view.layoutIfNeeded()
        #expect(view.kind == .normal)
        #expect(view.layer.backgroundColor == UIColor.white.cgColor)
        #expect(view.layer.borderColor == blue.cgColor)
        #expect(view.layer.borderWidth == 3)
        #expect(view.numberLabel.textColor == blue)
    }

    @Test("Boarding/alighting: filled line colour + white digits")
    func emphasizedStyle() {
        let red = UIColor.systemRed
        let view = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        view.configure(
            numberLabel: "3",
            lineColor: red,
            diameter: 28,
            kind: .emphasized,
            isFirst: false,
            isLast: false
        )
        view.layoutIfNeeded()
        #expect(view.kind == .emphasized)
        #expect(view.layer.backgroundColor == red.cgColor)
        #expect(view.numberLabel.textColor == UIColor.white)
        #expect(view.layer.borderWidth == 0)
    }

    @Test("Outside-leg: lighter tint, same size, still tappable")
    func outsideStyle() {
        let green = UIColor.systemGreen
        let view = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        view.configure(
            numberLabel: "9",
            lineColor: green,
            diameter: 28,
            kind: .outside,
            isFirst: false,
            isLast: false
        )
        view.layoutIfNeeded()
        #expect(view.kind == .outside)
        #expect(view.bounds.size.width == 28, "outside stop not smaller")
        #expect(view.layer.borderWidth == 3)
        #expect(view.layer.borderColor == green.withAlphaComponent(0.45).cgColor)
    }

    @Test("First stop shows flag.fill start glyph, last shows flag.checkered finish glyph")
    func glyphs() {
        let first = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        first.configure(
            numberLabel: "1",
            lineColor: .systemBlue,
            diameter: 34,
            kind: .normal,
            isFirst: true,
            isLast: false
        )
        first.layoutIfNeeded()
        #expect(first.glyphView.isHidden == false)
        #expect(first.glyphView.image != nil)

        let last = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        last.configure(
            numberLabel: "8",
            lineColor: .systemBlue,
            diameter: 34,
            kind: .normal,
            isFirst: false,
            isLast: true
        )
        last.layoutIfNeeded()
        #expect(last.glyphView.isHidden == false)
        #expect(last.glyphView.image != nil)

        let mid = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        mid.configure(
            numberLabel: "4",
            lineColor: .systemBlue,
            diameter: 28,
            kind: .normal,
            isFirst: false,
            isLast: false
        )
        mid.layoutIfNeeded()
        #expect(mid.glyphView.isHidden == true, "mid stops have no glyph")
    }

    @Test("Digits are at least 13 pt")
    func digitSize() {
        let view = BusStopNumberedView(annotation: nil, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
        view.configure(
            numberLabel: "5",
            lineColor: .systemBlue,
            diameter: 28,
            kind: .normal,
            isFirst: false,
            isLast: false
        )
        view.layoutIfNeeded()
        // systemFont(ofSize: 13, weight: .semibold) scaled; point size >= 13.
        #expect(view.numberLabel.font.pointSize >= 13)
    }
}
