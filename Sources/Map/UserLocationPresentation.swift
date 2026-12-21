import CoreLocation
import Foundation

/// Pure decisions behind the map's user marker and the followed-vehicle badge.
/// Keeping them here makes retention, accuracy/heading filtering and camera
/// follow policy testable without a live `MKMapView`.
enum UserLocationPresentation {
    /// Largest accuracy radius drawn as a circle. Wider cell/Wi-Fi fixes add
    /// noise instead of useful precision, so the map simply omits the circle.
    static let maxAccuracyRadius: CLLocationDistance = 250

    /// Shows the latest fix, or keeps the last known position while Core
    /// Location is briefly without a fix. Bogus coordinates (NaN, out of
    /// range, Null Island) are ignored so the avatar is never placed on the
    /// open ocean. A valid fix outside the Naples service area is still
    /// shown (the avatar marks where the rider is); only map centring is
    /// gated on the service area.
    static func displayedCoordinate(
        fix: CLLocationCoordinate2D?,
        lastKnown: CLLocationCoordinate2D?
    ) -> CLLocationCoordinate2D? {
        if let fix, LocationValidation.isValidCoordinate(fix) { return fix }
        if let lastKnown, LocationValidation.isValidCoordinate(lastKnown) { return lastKnown }
        return nil
    }

    /// True when a retained position is shown in place of a missing fix, so
    /// the UI can honestly say it is searching for location again.
    static func isSearching(
        fix: CLLocationCoordinate2D?,
        lastKnown: CLLocationCoordinate2D?
    ) -> Bool {
        let usableFix = fix.flatMap { LocationValidation.isValidCoordinate($0) ? $0 : nil }
        let usableLastKnown = lastKnown.flatMap { LocationValidation.isValidCoordinate($0) ? $0 : nil }
        return usableFix == nil && usableLastKnown != nil
    }

    /// Only a positive, finite and reasonably tight accuracy is worth drawing.
    static func accuracyRadius(_ accuracy: CLLocationDistance?) -> CLLocationDistance? {
        guard let accuracy, accuracy.isFinite, accuracy > 0, accuracy <= maxAccuracyRadius else {
            return nil
        }
        return accuracy
    }

    /// `CLLocation.course` is negative when unavailable; a heading cone needs
    /// a valid bearing in [0, 360).
    static func heading(from course: CLLocationDirection?) -> CLLocationDirection? {
        guard let course, course.isFinite, course >= 0, course < 360 else { return nil }
        return course
    }

    /// Only the vehicle currently followed during a trip gets the distinct
    /// followed marker.
    static func followedVehicleID(
        focusVehicleID: String?,
        isRiding: Bool
    ) -> String? {
        guard isRiding, let focusVehicleID, !focusVehicleID.isEmpty else { return nil }
        return focusVehicleID
    }
}

/// Whether the map camera should keep following the rider's location during a
/// trip. Panning/pinching turns follow off; the Recenter button turns it back
/// on, and starting a new trip always starts in follow mode.
enum MapFollowPolicy {
    static func followsUserDuringTrip(
        isRiding: Bool,
        wasRiding: Bool,
        recenterRequested: Bool,
        followsUser: Bool,
        userIsInteracting: Bool
    ) -> Bool {
        guard isRiding else { return false }
        if recenterRequested || !wasRiding { return true }
        if userIsInteracting { return false }
        return followsUser
    }
}
