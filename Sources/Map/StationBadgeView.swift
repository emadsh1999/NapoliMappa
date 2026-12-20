import MapKit
import UIKit

/// An Apple Maps-style station badge: a filled circle in the line colour (or a
/// neutral blue-grey at interchanges) with a clear white SF Symbol glyph on
/// top. Sized so it never shrinks below the minimum at any zoom:
/// 28 pt local, 34 pt interchange, 40 pt central; glyph at least 14 pt.
final class StationBadgeView: MKAnnotationView {
    static let reuseIdentifier = "StationBadgeView"

    /// Neutral fill for stations served by more than one line mode.
    static let interchangeFill = UIColor(
        red: 0.42, green: 0.50, blue: 0.58, alpha: 1
    )

    let iconView = UIImageView()
    var badgeColor: UIColor = .secondaryLabel
    var diameter: CGFloat = 28
    var symbolName: String?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = .zero
        centerOffset = .zero
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        canShowCallout = false
        collisionMode = .circle
        clusteringIdentifier = nil
        displayPriority = .defaultHigh
        zPriority = .defaultUnselected

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 2)

        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(
        fillColor: UIColor,
        diameter: CGFloat,
        symbol: String?,
        emphasized: Bool
    ) {
        self.badgeColor = fillColor
        self.symbolName = symbol
        let target = max(diameter, minimumDiameter(emphasized: emphasized))
        self.diameter = target
        bounds = CGRect(origin: .zero, size: CGSize(width: target, height: target))
        frame = bounds
        setNeedsDisplay()
        setNeedsLayout()
    }

    private func minimumDiameter(emphasized: Bool) -> CGFloat {
        emphasized ? 34 : 28
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = bounds.width * 0.22
        iconView.frame = bounds.insetBy(dx: inset, dy: inset)
        setSymbol(symbolName, for: bounds.width)
        layer.shadowPath = UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).cgPath
    }

    func setSymbol(_ symbol: String?, for diameter: CGFloat) {
        iconView.image = symbol.flatMap {
            UIImage(
                systemName: $0,
                withConfiguration: UIImage.SymbolConfiguration(
                    pointSize: max(14, diameter * 0.5),
                    weight: .bold
                )
            )
        }
        iconView.tintColor = .white
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(1, min(bounds.width, bounds.height) / 2 - 1)

        // Filled badge in the line colour.
        context.setFillColor(badgeColor.cgColor)
        context.fillEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))

        // Thin white outline so the badge reads on both light and dark maps.
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(1.5)
        context.strokeEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        badgeColor = .secondaryLabel
        diameter = 28
        symbolName = nil
        iconView.image = nil
    }
}
