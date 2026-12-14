import MapKit
import UIKit

/// The little person that replaces MapKit's blue user dot.
final class PersonAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "PersonAnnotationView"

    private let bubble = UIView()
    private let avatarLabel = UILabel()

    private(set) var isTired = false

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

        bubble.addSubview(avatarLabel)
        addSubview(bubble)
    }

    func setTired(_ tired: Bool) {
        guard tired != isTired else { return }
        isTired = tired
        avatarLabel.text = tired ? "😴" : "🚶"
        bubble.layer.borderColor = (tired ? UIColor.systemOrange : UIColor.systemBlue).cgColor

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

    func setRiding(_ riding: Bool) {
        bubble.layer.borderWidth = riding ? 4 : 3
        bubble.layer.borderColor = (riding ? UIColor.systemGreen : UIColor.systemBlue).cgColor
        bubble.transform = riding ? CGAffineTransform(scaleX: 1.15, y: 1.15) : .identity
    }
}
