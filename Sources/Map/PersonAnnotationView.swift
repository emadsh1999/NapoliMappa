import MapKit
import UIKit

/// The little person that replaces MapKit's blue user dot.
///
/// It is never hidden: while a trip is followed it keeps showing the rider's
/// position with a green "riding" style (plus a heading cone when Core
/// Location supplies a course and an accuracy circle drawn by the map). When
/// a fix briefly disappears the view stays on the retained coordinate with a
/// small searching badge.
final class PersonAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "PersonAnnotationView"

    private let coneLayer = CAShapeLayer()
    private let bubble = UIView()
    private let avatarLabel = UILabel()
    private let searchBadge = UIView()
    private let searchIcon = UIImageView(image: UIImage(systemName: "location"))

    private(set) var isTired = false
    private(set) var isRiding = false
    private(set) var isSearching = false
    private var heading: CLLocationDirection?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 46, height: 46)
        centerOffset = CGPoint(x: 0, y: -23)
        backgroundColor = .clear
        canShowCallout = false
        isUserInteractionEnabled = false
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        // Heading cone sits below the avatar bubble and rotates around the
        // annotation's centre. Its wedge extends upward from the centre.
        coneLayer.frame = bounds
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let cone = UIBezierPath()
        cone.move(to: center)
        cone.addLine(to: CGPoint(x: center.x - 14, y: -12))
        cone.addQuadCurve(
            to: CGPoint(x: center.x + 14, y: -12),
            controlPoint: CGPoint(x: center.x, y: -18)
        )
        cone.close()
        coneLayer.path = cone.cgPath
        coneLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.24).cgColor
        coneLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.38).cgColor
        coneLayer.lineWidth = 1
        coneLayer.isHidden = true
        layer.addSublayer(coneLayer)

        bubble.frame = bounds
        bubble.layer.cornerRadius = bounds.width / 2
        bubble.backgroundColor = .systemBackground
        bubble.layer.borderWidth = 3
        bubble.layer.borderColor = UIColor.systemBlue.cgColor
        bubble.layer.shadowColor = UIColor.black.cgColor
        bubble.layer.shadowOpacity = 0.25
        bubble.layer.shadowRadius = 6
        bubble.layer.shadowOffset = CGSize(width: 0, height: 3)

        avatarLabel.frame = bubble.bounds
        avatarLabel.textAlignment = .center
        avatarLabel.font = .systemFont(ofSize: 25)
        avatarLabel.text = "🚶"
        avatarLabel.isAccessibilityElement = false

        bubble.addSubview(avatarLabel)
        addSubview(bubble)

        searchBadge.frame = CGRect(x: 31, y: 30, width: 18, height: 18)
        searchBadge.backgroundColor = .systemBackground
        searchBadge.layer.cornerRadius = 9
        searchBadge.layer.borderWidth = 2
        searchBadge.layer.borderColor = UIColor.systemBlue.cgColor
        searchBadge.isHidden = true
        searchIcon.frame = searchBadge.bounds.insetBy(dx: 4, dy: 4)
        searchIcon.contentMode = .scaleAspectFit
        searchIcon.tintColor = .systemBlue
        searchBadge.addSubview(searchIcon)
        addSubview(searchBadge)

        isAccessibilityElement = true
        accessibilityIdentifier = "map-user-marker"
        accessibilityTraits = .image
        updateAccessibility()
    }

    func setTired(_ tired: Bool) {
        guard tired != isTired else { return }
        isTired = tired
        avatarLabel.text = tired ? "😴" : "🚶"
        applyStyle()

        if tired {
            let bounce = CABasicAnimation(keyPath: "transform.translation.y")
            bounce.fromValue = 0
            bounce.toValue = -3
            bounce.duration = 0.6
            bounce.autoreverses = true
            bounce.repeatCount = .infinity
            bubble.layer.add(bounce, forKey: "tiredBounce")
        } else {
            bubble.layer.removeAnimation(forKey: "tiredBounce")
        }
    }

    /// Riding keeps the person visible with a green style and a slightly
    /// larger avatar; it never hides the marker.
    func setRiding(_ riding: Bool) {
        guard riding != isRiding else { return }
        isRiding = riding
        applyStyle()
    }

    /// Shows the small badge and accessible copy while a retained position is
    /// displayed waiting for a fresh fix.
    func setSearching(_ searching: Bool) {
        guard searching != isSearching else { return }
        isSearching = searching
        searchBadge.isHidden = !searching
        applyStyle()
    }

    /// Rotates the heading cone; nil (Core Location course unavailable) hides
    /// the cone without affecting the avatar.
    func setHeading(_ direction: CLLocationDirection?) {
        guard direction != heading else { return }
        heading = direction
        guard let direction else {
            coneLayer.isHidden = true
            return
        }
        coneLayer.isHidden = false
        coneLayer.setAffineTransform(CGAffineTransform(rotationAngle: direction * .pi / 180))
    }

    private func applyStyle() {
        let accent: UIColor
        if isSearching {
            accent = .systemGray
        } else if isRiding {
            accent = .systemGreen
        } else if isTired {
            accent = .systemOrange
        } else {
            accent = .systemBlue
        }
        bubble.layer.borderWidth = isRiding ? 4 : 3
        bubble.layer.borderColor = accent.cgColor
        bubble.transform = isRiding ? CGAffineTransform(scaleX: 1.15, y: 1.15) : .identity
        searchBadge.layer.borderColor = accent.cgColor
        searchIcon.tintColor = accent
        coneLayer.fillColor = accent.withAlphaComponent(0.22).cgColor
        coneLayer.strokeColor = accent.withAlphaComponent(0.38).cgColor
        updateAccessibility()
    }

    private func updateAccessibility() {
        if isRiding {
            accessibilityLabel = isSearching
                ? String(localized: "Your location, following trip, searching for location")
                : String(localized: "Your location, following trip")
        } else if isSearching {
            accessibilityLabel = String(localized: "Your location, searching for location")
        } else {
            accessibilityLabel = String(localized: "Your location")
        }
    }
}
