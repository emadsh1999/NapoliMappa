import Testing
import MapKit
@testable import HowToGo

@Suite("Map camera helper")
struct MapCameraTests {
    private let center = CLLocationCoordinate2D(latitude: 40.84856, longitude: 14.24964)

    @Test("3D uses a realistic, pitched camera; 2D is flat")
    func pitchAndElevation() {
        #expect(MapCameraHelper.pitch(is3D: true) == 60)
        #expect(MapCameraHelper.pitch(is3D: false) == 0)
        #expect(MapCameraHelper.elevationStyle(is3D: true) == .realistic)
        #expect(MapCameraHelper.elevationStyle(is3D: false) == .flat)
    }

    @Test("Toggling only changes pitch and keeps centre, zoom and heading")
    func cameraTogglePreservesView() {
        let current = MKMapCamera(
            lookingAtCenter: center,
            fromDistance: 2_400,
            pitch: 0,
            heading: 42
        )

        let threeD = MapCameraHelper.camera(from: current, is3D: true)
        #expect(threeD.pitch == 60)
        #expect(threeD.centerCoordinate.latitude == center.latitude)
        #expect(threeD.centerCoordinate.longitude == center.longitude)
        #expect(threeD.centerCoordinateDistance == 2_400)
        #expect(threeD.heading == 42)

        let twoD = MapCameraHelper.camera(from: threeD, is3D: false)
        #expect(twoD.pitch == 0)
        #expect(twoD.centerCoordinateDistance == 2_400)
        #expect(twoD.heading == 42)
    }

    @Test("Centered camera applies mode pitch and heading")
    func centeredCamera() {
        let camera = MapCameraHelper.centeredCamera(at: center, distance: 2_500, heading: 15, is3D: true)
        #expect(camera.pitch == 60)
        #expect(camera.heading == 15)
        #expect(camera.centerCoordinate.latitude == center.latitude)
        #expect(camera.centerCoordinate.longitude == center.longitude)
    }

    @Test("Following preserves the rider's chosen pitch, zoom and heading")
    func followPreservesPitch() {
        let camera = MKMapCamera(
            lookingAtCenter: center,
            fromDistance: 1_800,
            pitch: 60,
            heading: 120
        )
        let followed = MapCameraHelper.camera(
            from: camera,
            centeredAt: CLLocationCoordinate2D(latitude: 40.850, longitude: 14.260)
        )
        #expect(followed.pitch == 60)
        #expect(followed.centerCoordinateDistance == 1_800)
        #expect(followed.heading == 120)
        #expect(followed.centerCoordinate.latitude == 40.850)
        #expect(followed.centerCoordinate.longitude == 14.260)
    }

    @Test("A fitted region that flattens the camera restores only the 3D pitch")
    func pitchRestoreAfterFit() {
        // setVisibleMapRect resets a pitched camera to flat; the delegate asks
        // for a restore only when 3D was chosen and the pitch no longer matches.
        #expect(MapCameraHelper.needsPitchRestore(currentPitch: 0, is3D: true))
        #expect(!MapCameraHelper.needsPitchRestore(currentPitch: 60, is3D: true))
        #expect(!MapCameraHelper.needsPitchRestore(currentPitch: 0, is3D: false))
        #expect(!MapCameraHelper.needsPitchRestore(currentPitch: 35, is3D: false))

        let fitted = MKMapCamera(
            lookingAtCenter: CLLocationCoordinate2D(latitude: 40.852, longitude: 14.270),
            fromDistance: 4_200,
            pitch: 0,
            heading: 25
        )
        let restored = MapCameraHelper.camera(from: fitted, is3D: true)
        #expect(restored.pitch == 60)
        #expect(restored.centerCoordinate.latitude == 40.852, "the fitted centre is not moved")
        #expect(restored.centerCoordinateDistance == 4_200, "the fitted zoom is not changed")
        #expect(restored.heading == 25)
    }

    @Test("Every layer builds the matching configuration and elevation")
    func layerConfigurations() {
        #expect(MapLayerOption.allCases.count == 3)
        #expect(MapCameraHelper.configuration(for: .standard, is3D: false) is MKStandardMapConfiguration)
        #expect(MapCameraHelper.configuration(for: .standard, is3D: true) is MKStandardMapConfiguration)
        #expect(MapCameraHelper.configuration(for: .hybrid, is3D: true) is MKHybridMapConfiguration)
        #expect(MapCameraHelper.configuration(for: .satellite, is3D: false) is MKImageryMapConfiguration)

        let threeD = MapCameraHelper.configuration(for: .standard, is3D: true)
        #expect(threeD.elevationStyle == .realistic)
        let twoD = MapCameraHelper.configuration(for: .satellite, is3D: false)
        #expect(twoD.elevationStyle == .flat)
    }
}
