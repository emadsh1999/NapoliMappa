import MapKit
import UIKit

/// The line chips shown in a station's callout. The callout title carries the
/// station name; this accessory carries the lines in their own colours.
final class StationCalloutView: UIView {
    private let label = UILabel()

    init(lines: [StationLine], modeName: String) {
        super.init(frame: CGRect(x: 0, y: 0, width: 220, height: 22))
        label.frame = bounds
        label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 12, weight: .semibold))
        label.textColor = .label
        label.adjustsFontForContentSizeCategory = true
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        accessibilityLabel = "\(modeName): \(lines.map(\.shortName).joined(separator: ", "))"

        let text = NSMutableAttributedString()
        for (index, line) in lines.prefix(6).enumerated() {
            if index > 0 {
                text.append(NSAttributedString(
                    string: "   ",
                    attributes: [.foregroundColor: UIColor.secondaryLabel]
                ))
            }
            text.append(NSAttributedString(
                string: "● ",
                attributes: [.foregroundColor: line.color.uiColor]
            ))
            text.append(NSAttributedString(
                string: line.shortName,
                attributes: [.foregroundColor: UIColor.label]
            ))
        }
        label.attributedText = text
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}

/// A cluster of rail stations while zoomed out.
final class StationClusterView: MKAnnotationView {
    static let reuseIdentifier = "StationClusterView"

    private let countLabel = UILabel()
    private var count = 0

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 30, height: 30)
        centerOffset = .zero
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        canShowCallout = false
        collisionMode = .circle
        clusteringIdentifier = nil
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)

        countLabel.frame = bounds
        countLabel.textAlignment = .center
        countLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 11, weight: .bold))
        countLabel.textColor = .label
        countLabel.adjustsFontForContentSizeCategory = true
        addSubview(countLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(count: Int, title: String?) {
        self.count = count
        countLabel.text = "\(count)"
        accessibilityLabel = title ?? String(localized: "\(count) stations")
        isAccessibilityElement = true
        accessibilityTraits = .button
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        countLabel.frame = bounds
        layer.shadowPath = UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).cgPath
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let circle = bounds.insetBy(dx: 1, dy: 1)
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: circle)
        context.setStrokeColor(UIColor.systemGray.withAlphaComponent(0.8).cgColor)
        context.setLineWidth(2)
        context.strokeEllipse(in: circle)
    }
}

/// A separate, collision-managed text label below a station circle.
final class StopLabelView: MKAnnotationView {
    static let reuseIdentifier = "StopLabelView"

    private let label = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 120, height: 18)
        centerOffset = CGPoint(x: 0, y: 19)
        backgroundColor = .clear
        canShowCallout = false
        isUserInteractionEnabled = false
        collisionMode = .rectangle
        clusteringIdentifier = nil

        label.frame = bounds
        label.textAlignment = .center
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .semibold))
        label.textColor = .label
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 1
        label.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.82)
        label.layer.cornerRadius = 4
        label.layer.masksToBounds = true
        // Thin halo around the name so it stays legible over any map colour.
        label.layer.borderWidth = 0.5
        label.layer.borderColor = UIColor.label.withAlphaComponent(0.35).cgColor
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(text: String, isKey: Bool, offsetY: CGFloat = 19) {
        label.text = text
        let size = label.intrinsicContentSize
        let width = min(230, max(30, size.width + 10))
        let height = max(18, size.height + 2)
        frame.size = CGSize(width: width, height: height)
        label.frame = bounds
        // `offsetY` is the distance from the marker centre to the top edge of
        // the label area; add half the label height to centre the label there.
        centerOffset = CGPoint(x: 0, y: offsetY + height / 2)
        displayPriority = isKey ? .required : .defaultHigh
        accessibilityLabel = text
    }
}

/// The little "Walk 4 min" pill at a transfer between two ride legs.
final class TransferWalkAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "TransferWalkAnnotationView"

    private let bubble = UIView()
    private let iconView = UIImageView()
    private let textLabel = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 92, height: 24)
        centerOffset = .zero
        backgroundColor = .clear
        canShowCallout = false
        isUserInteractionEnabled = false
        collisionMode = .rectangle
        clusteringIdentifier = nil
        displayPriority = .defaultHigh

        bubble.frame = bounds
        bubble.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.9)
        bubble.layer.cornerRadius = 10
        bubble.layer.borderWidth = 1
        bubble.layer.borderColor = UIColor.systemGray.withAlphaComponent(0.3).cgColor
        bubble.isUserInteractionEnabled = false

        iconView.image = UIImage(
            systemName: "figure.walk",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .center
        iconView.frame = CGRect(x: 6, y: 4, width: 14, height: 16)

        textLabel.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 10.5, weight: .semibold))
        textLabel.textColor = .label
        textLabel.adjustsFontForContentSizeCategory = true
        textLabel.frame = CGRect(x: 22, y: 3, width: 64, height: 18)

        bubble.addSubview(iconView)
        bubble.addSubview(textLabel)
        addSubview(bubble)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(minutes: Int) {
        let text = String(localized: "Walk \(minutes) min")
        textLabel.text = text
        let size = textLabel.intrinsicContentSize
        let width = min(170, max(64, size.width + 32))
        let height = max(24, size.height + 6)
        frame.size = CGSize(width: width, height: height)
        bubble.frame = bounds
        bubble.layer.cornerRadius = min(10, height / 2)
        textLabel.frame = CGRect(x: 22, y: (height - size.height) / 2, width: width - 28, height: size.height)
        accessibilityLabel = text
    }
}
