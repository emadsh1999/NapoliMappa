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
