import MapKit
import UIKit

/// Draws a white station circle with a coloured (or segmented) ring. The same
/// view class is used for bus stops, with a smaller diameter and a single
/// route colour.
class StopCircleAnnotationView: MKAnnotationView {
    private let iconView = UIImageView()
    private var ringColors: [UIColor] = []
    private var ringWidth: CGFloat = 3
    private var iconName: String?
    private var iconTint: UIColor = .label
    private var faded = false

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 18, height: 18)
        centerOffset = .zero
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        canShowCallout = true
        collisionMode = .circle
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 2
        layer.shadowOffset = CGSize(width: 0, height: 1)

        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(
        ringColors: [UIColor],
        diameter: CGFloat,
        lineWidth: CGFloat,
        icon: String?,
        iconTint: UIColor,
        faded: Bool
    ) {
        self.ringColors = ringColors
        self.ringWidth = lineWidth
        self.iconName = icon
        self.iconTint = iconTint
        self.faded = faded
        alpha = faded ? 0.48 : 1

        let size = CGSize(width: diameter, height: diameter)
        if bounds.size != size {
            bounds = CGRect(origin: .zero, size: size)
            frame.size = size
        }
        centerOffset = .zero
        setNeedsDisplay()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = max(2, bounds.width * 0.18)
        iconView.frame = bounds.insetBy(dx: inset, dy: inset)
        let pointSize = max(7, bounds.width * 0.44)
        iconView.image = iconName.flatMap {
            UIImage(
                systemName: $0,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .bold)
            )
        }
        iconView.tintColor = iconTint
        layer.shadowPath = UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).cgPath
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(1, min(bounds.width, bounds.height) / 2 - ringWidth / 2 - 0.5)

        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))

        let colors = ringColors.isEmpty ? [UIColor.systemGray] : ringColors
        context.setLineWidth(ringWidth)
        context.setLineCap(.butt)

        if colors.count == 1 {
            context.setStrokeColor(colors[0].cgColor)
            context.strokeEllipse(in: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            return
        }

        guard colors.count <= 4 else {
            // A busy interchange reads better as a neutral station circle than
            // as a confetti of tiny line segments.
            context.setStrokeColor(UIColor.systemGray.cgColor)
            context.strokeEllipse(in: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            ))
            return
        }

        let gap: CGFloat = 0.22
        let count = CGFloat(colors.count)
        let arc = (2 * .pi - gap * count) / count
        var start = -.pi / 2 + gap / 2
        for color in colors {
            let path = UIBezierPath(
                arcCenter: center,
                radius: radius,
                startAngle: start,
                endAngle: start + arc,
                clockwise: true
            )
            color.setStroke()
            path.lineWidth = ringWidth
            path.lineCapStyle = .butt
            path.stroke()
            start += arc + gap
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        ringColors = []
        iconName = nil
        iconView.image = nil
        alpha = 1
    }
}

final class StationAnnotationView: StopCircleAnnotationView {
    static let reuseIdentifier = "StationAnnotationView"

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // Zoom importance already reduces the station set; clustering would
        // hide the remaining main stations at city level, so it stays off.
        clusteringIdentifier = nil
        collisionMode = .circle
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}

final class BusStopAnnotationView: StopCircleAnnotationView {
    static let reuseIdentifier = "BusStopAnnotationView"

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // Every stop of the chosen line must stay visible, so bus stops are
        // never clustered away; collisionMode is a circle from the base view.
        clusteringIdentifier = nil
        collisionMode = .circle
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}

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

    func configure(text: String, isKey: Bool) {
        label.text = text
        let size = label.intrinsicContentSize
        let width = min(230, max(30, size.width + 10))
        let height = max(18, size.height + 2)
        frame.size = CGSize(width: width, height: height)
        label.frame = bounds
        centerOffset = CGPoint(x: 0, y: 19 + (height - 18) / 2)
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
