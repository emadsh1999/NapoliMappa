import MapKit
import UIKit

/// A small bus/train avatar that sits on the line and moves along the route.
/// When its vehicle is the one being followed during a trip, it gains a
/// distinct green ring, label and location badge so it can never be confused
/// with the rider's own person marker.
final class VehicleAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "VehicleAnnotationView"

    private let bubble = UIView()
    private let emojiLabel = UILabel()
    private let routeLabel = UILabel()
    private let highlightRing = UIView()
    private let liveDot = UIView()
    private let followBadge = UIView()
    private let followIcon = UIImageView(image: UIImage(systemName: "location.fill"))

    private var routeShortName = ""
    private var isRealtime = false
    private var routeColor: UIColor = .label
    private(set) var isFollowed = false

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 54, height: 62)
        centerOffset = CGPoint(x: 0, y: -31)
        backgroundColor = .clear
        canShowCallout = false
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        highlightRing.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        highlightRing.layer.cornerRadius = 25
        highlightRing.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.18)
        highlightRing.layer.borderWidth = 2
        highlightRing.layer.borderColor = UIColor.systemGreen.withAlphaComponent(0.85).cgColor
        highlightRing.isHidden = true
        addSubview(highlightRing)

        bubble.frame = CGRect(x: 2, y: 2, width: 46, height: 46)
        bubble.layer.cornerRadius = 14
        bubble.backgroundColor = .systemBackground
        bubble.layer.borderWidth = 2
        bubble.layer.borderColor = UIColor.label.withAlphaComponent(0.15).cgColor
        bubble.layer.shadowColor = UIColor.black.cgColor
        bubble.layer.shadowOpacity = 0.22
        bubble.layer.shadowRadius = 5
        bubble.layer.shadowOffset = CGSize(width: 0, height: 3)

        emojiLabel.frame = bubble.bounds
        emojiLabel.textAlignment = .center
        emojiLabel.font = .systemFont(ofSize: 24)
        bubble.addSubview(emojiLabel)

        liveDot.frame = CGRect(x: 40, y: 4, width: 12, height: 12)
        liveDot.layer.cornerRadius = 6
        liveDot.backgroundColor = .systemGreen
        liveDot.layer.borderWidth = 2
        liveDot.layer.borderColor = UIColor.systemBackground.cgColor
        liveDot.isHidden = true

        routeLabel.frame = CGRect(x: -6, y: 46, width: 66, height: 16)
        routeLabel.textAlignment = .center
        routeLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        routeLabel.textColor = .label
        routeLabel.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.85)
        routeLabel.layer.cornerRadius = 5
        routeLabel.layer.borderWidth = 0
        routeLabel.layer.borderColor = UIColor.systemGreen.cgColor
        routeLabel.clipsToBounds = true

        followBadge.frame = CGRect(x: 38, y: -4, width: 18, height: 18)
        followBadge.backgroundColor = .systemGreen
        followBadge.layer.cornerRadius = 9
        followBadge.layer.borderWidth = 2
        followBadge.layer.borderColor = UIColor.systemBackground.cgColor
        followBadge.isHidden = true
        followIcon.frame = followBadge.bounds.insetBy(dx: 4, dy: 4)
        followIcon.contentMode = .scaleAspectFit
        followIcon.tintColor = .white
        followBadge.addSubview(followIcon)
        addSubview(followBadge)

        addSubview(bubble)
        addSubview(liveDot)
        addSubview(routeLabel)

        isAccessibilityElement = true
        accessibilityTraits = .image
    }

    func configure(mode: TransitMode, routeShortName: String, isRealtime: Bool, color: RouteColor) {
        self.routeShortName = routeShortName
        self.isRealtime = isRealtime
        self.routeColor = color.uiColor
        emojiLabel.text = mode.emoji
        routeLabel.text = routeShortName
        liveDot.isHidden = !isRealtime
        liveDot.backgroundColor = isRealtime ? .systemGreen : color.uiColor
        bubble.backgroundColor = color.uiColor.withAlphaComponent(0.12)
        bubble.layer.borderColor = color.uiColor.withAlphaComponent(0.5).cgColor
        applyStyle()
    }

    /// True when the rider is following this exact vehicle.
    func setHighlightedAsRider(_ riding: Bool) {
        guard riding != isFollowed else { return }
        isFollowed = riding
        applyStyle()
    }

    private func applyStyle() {
        highlightRing.isHidden = !isFollowed
        followBadge.isHidden = !isFollowed
        bubble.layer.borderWidth = isFollowed ? 3 : 2
        bubble.layer.borderColor = (isFollowed
            ? UIColor.systemGreen
            : routeColor.withAlphaComponent(0.5)).cgColor
        routeLabel.backgroundColor = isFollowed
            ? .systemGreen
            : UIColor.systemBackground.withAlphaComponent(0.85)
        routeLabel.textColor = isFollowed ? .white : (isRealtime ? routeColor : .label)
        routeLabel.layer.borderWidth = isFollowed ? 1 : 0
        accessibilityLabel = isFollowed
            ? String(format: String(localized: "Followed vehicle %@"), routeShortName)
            : String(format: String(localized: "Vehicle %@"), routeShortName)
    }
}
