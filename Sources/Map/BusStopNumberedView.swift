import MapKit
import UIKit

/// A numbered bus-stop badge: a white circle with a 3 pt line-colour ring and
/// bold rounded digits in the line colour. First/last stops are 34 pt, every
/// other stop a minimum of 28 pt, and the badge never shrinks at any zoom —
/// decluttering hides whole markers instead.
///
/// Boarding/alighting stops invert (filled line colour, white digits).
/// Outside-leg stops use a lighter tint but stay the same size and tappable.
final class BusStopNumberedView: MKAnnotationView {
    static let reuseIdentifier = "BusStopNumberedView"

    let numberLabel = UILabel()
    let glyphView = UIImageView()
    var lineColor: UIColor = .systemBlue
    var diameter: CGFloat = 28
    var kind: Kind = .normal

    /// How the badge should be styled.
    enum Kind: Equatable {
        /// Ordinary stop on the line: white fill, line-colour ring, digits in
        /// the line colour.
        case normal
        /// Boarding or alighting stop: filled line colour, white digits.
        case emphasized
        /// Stop outside the boarding-to-alighting span: lighter tint, same
        /// size, still tappable.
        case outside
    }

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
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)

        numberLabel.textAlignment = .center
        numberLabel.backgroundColor = .clear
        numberLabel.adjustsFontForContentSizeCategory = true
        numberLabel.lineBreakMode = .byClipping
        addSubview(numberLabel)

        glyphView.contentMode = .center
        glyphView.isUserInteractionEnabled = false
        addSubview(glyphView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(
        numberLabel: String?,
        lineColor: UIColor,
        diameter: CGFloat,
        kind: Kind,
        isFirst: Bool,
        isLast: Bool
    ) {
        self.lineColor = lineColor
        self.kind = kind
        var target = diameter
        // First/last stops are 34 pt; everything else a minimum of 28 pt.
        if isFirst || isLast {
            target = max(target, 34)
        } else if kind == .normal || kind == .outside {
            target = max(target, 28)
        }
        self.diameter = target
        // Always size the badge: bounds starts at zero, so even an unchanged
        // target must be applied at least once.
        bounds = CGRect(origin: .zero, size: CGSize(width: target, height: target))
        frame = bounds
        setNeedsDisplay()
        setNeedsLayout()
        setNumber(numberLabel, kind: kind, isFirst: isFirst, isLast: isLast)
    }

    private func setNumber(_ text: String?, kind: Kind, isFirst: Bool, isLast: Bool) {
        if let text, kind != .normal {
            // Emphasised or outside stops: still show the number.
            numberLabel.text = text
        } else {
            numberLabel.text = text
        }
        let showGlyph = isFirst || isLast
        glyphView.isHidden = !showGlyph
        if showGlyph {
            glyphView.image = UIImage(
                systemName: isFirst ? "flag.fill" : "flag.checkered",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: max(13, diameter * 0.35), weight: .bold)
            )
            glyphView.tintColor = .white
        }
        applyKind(kind)
        setNeedsLayout()
    }

    private func applyKind(_ kind: Kind) {
        switch kind {
        case .normal:
            numberLabel.textColor = lineColor
            numberLabel.font = UIFontMetrics(forTextStyle: .caption1)
                .scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
            layer.borderWidth = 3
            layer.borderColor = lineColor.cgColor
            layer.backgroundColor = UIColor.white.cgColor
        case .emphasized:
            numberLabel.textColor = .white
            numberLabel.font = UIFontMetrics(forTextStyle: .caption1)
                .scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
            layer.borderWidth = 0
            layer.backgroundColor = lineColor.cgColor
        case .outside:
            numberLabel.textColor = lineColor.withAlphaComponent(0.6)
            numberLabel.font = UIFontMetrics(forTextStyle: .caption1)
                .scaledFont(for: .systemFont(ofSize: 13, weight: .semibold))
            layer.borderWidth = 3
            layer.borderColor = lineColor.withAlphaComponent(0.45).cgColor
            layer.backgroundColor = UIColor.white.withAlphaComponent(0.85).cgColor
        }
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
        layer.masksToBounds = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        let glyphSize = min(size.width, size.height) * 0.5
        glyphView.frame = CGRect(
            x: (size.width - glyphSize) / 2,
            y: (size.height - glyphSize) / 2,
            width: glyphSize,
            height: glyphSize
        )
        let labelSize = numberLabel.intrinsicContentSize
        numberLabel.frame = CGRect(
            x: (size.width - labelSize.width) / 2,
            y: (size.height - labelSize.height) / 2,
            width: labelSize.width,
            height: labelSize.height
        )
        layer.cornerRadius = min(size.width, size.height) / 2
        layer.shadowPath = UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).cgPath
    }

    override func draw(_ rect: CGRect) {
        // The badge fill/ring are applied via layer in applyKind; this keeps
        // the view crisp at any scale.
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        lineColor = .systemBlue
        diameter = 28
        kind = .normal
        numberLabel.text = nil
        glyphView.image = nil
        glyphView.isHidden = true
        layer.borderWidth = 0
        layer.backgroundColor = nil
        layer.borderColor = nil
    }
}
