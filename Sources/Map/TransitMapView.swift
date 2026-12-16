import SwiftUI
import MapKit
import CoreLocation

struct TransitMapView: UIViewRepresentable {
    @Bindable var model: AppModel
    let is3D: Bool
    let style: MapLayerOption

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        context.coordinator.makeMapView()
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.update(with: model, is3D: is3D, style: style)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        private let mapView = MKMapView()
        private let naplesCenter = CLLocationCoordinate2D(latitude: 40.8442, longitude: 14.2585)

        private var personAnnotation: PersonAnnotation?
        private weak var personView: PersonAnnotationView?
        private var personTired = false
        private var personRiding = false

        private var stopAnnotation: StopAnnotation?
        private var destinationAnnotation: StopAnnotation?

        private var vehicleAnnotations: [String: VehicleAnnotation] = [:]
        private var focusVehicleID: String?
        private var isRiding = false

        private var routePolyline: MKPolyline?
        private var drawnDirectionID: String?
        private var didCenterOnUser = false
        private var lastRecenterToken = 0

        private var directionsPolylines: [MKPolyline] = []
        private var drawnOverlayID: String?
        private var overlayStyles: [ObjectIdentifier: OverlayStyle] = [:]
        private var lastFocusToken = 0

        private var compassButton: MKCompassButton?
        private var lastIs3D: Bool?
        private var lastStyle: MapLayerOption?
        private var currentIs3D = false

        func makeMapView() -> MKMapView {
            mapView.delegate = self
            mapView.showsUserLocation = false
            mapView.preferredConfiguration = MapCameraHelper.configuration(for: .standard, is3D: false)
            mapView.showsCompass = false
            mapView.isRotateEnabled = true
            mapView.isPitchEnabled = true
            let longPress = UILongPressGestureRecognizer(
                target: self,
                action: #selector(handleLongPress(_:))
            )
            longPress.minimumPressDuration = 0.45
            mapView.addGestureRecognizer(longPress)
            mapView.setRegion(
                MKCoordinateRegion(center: naplesCenter, latitudinalMeters: 5000, longitudinalMeters: 5000),
                animated: false
            )

            // Keep MapKit's native compass, but as our own adaptive button
            // outside the built-in chrome, so it matches the glass controls
            // and still resets north when tapped.
            let compass = MKCompassButton(mapView: mapView)
            compass.compassVisibility = .adaptive
            compass.translatesAutoresizingMaskIntoConstraints = false
            mapView.addSubview(compass)
            NSLayoutConstraint.activate([
                compass.leadingAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.leadingAnchor, constant: 16),
                compass.topAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.topAnchor, constant: 8)
            ])
            compassButton = compass

            return mapView
        }

        private weak var model: AppModel?

        func update(with model: AppModel, is3D: Bool, style: MapLayerOption) {
            self.model = model
            syncMapConfiguration(is3D: is3D, style: style)
            updatePerson(model)

            focusVehicleID = model.focusVehicleID
            isRiding = model.isRiding

            updateStop(model.selectedStop)
            updateDestination(place: model.pinnedPlace, trackedStop: model.trackedDestination)
            updateRoute(direction: model.selectedDirection, autoFit: model.directionsOverlay == nil)
            let previousOverlayID = drawnOverlayID
            updateDirectionsOverlay(model.directionsOverlay)
            let overlayDidChange = previousOverlayID != model.directionsOverlay?.id
            syncVehicles(model: model)

            if model.mapFocusToken != lastFocusToken {
                lastFocusToken = model.mapFocusToken
                fitFocus(model)
            } else if overlayDidChange, !model.isRiding {
                // Initial overlay, or late walking geometry: frame the current
                // leg (or the whole overlay when there is no focused leg).
                if model.selectedJourney != nil, model.focusedLeg != nil {
                    fitFocus(model)
                } else if let overlay = model.directionsOverlay {
                    fit(overlay.allCoordinates)
                }
            }

            if model.isRiding,
               let focusVehicleID,
               let annotation = vehicleAnnotations[focusVehicleID] {
                follow(annotation.coordinate)
            } else if model.recenterToken != lastRecenterToken {
                lastRecenterToken = model.recenterToken
                if let user = model.userCoordinate {
                    didCenterOnUser = true
                    center(on: user, distance: 2_500, animated: true)
                }
            } else if let user = model.userCoordinate,
                      !didCenterOnUser,
                      model.selectedDirection == nil,
                      model.directionsOverlay == nil,
                      model.pinnedPlace == nil {
                didCenterOnUser = true
                center(on: user, distance: 2_500, animated: true)
            }
        }

        // MARK: - Camera and layers

        /// Applies layer/elevation changes without jumping the camera: the
        /// centre, zoom and heading of the current camera are kept and only
        /// the pitch changes to match 2D or 3D.
        private func syncMapConfiguration(is3D: Bool, style: MapLayerOption) {
            guard lastIs3D != is3D || lastStyle != style else { return }
            let isInitial = lastIs3D == nil
            let previousCamera = mapView.camera
            mapView.preferredConfiguration = MapCameraHelper.configuration(for: style, is3D: is3D)
            currentIs3D = is3D
            mapView.setCamera(
                MapCameraHelper.camera(from: previousCamera, is3D: is3D),
                animated: !isInitial
            )
            lastIs3D = is3D
            lastStyle = style
        }

        private func center(on coordinate: CLLocationCoordinate2D, distance: CLLocationDistance, animated: Bool) {
            mapView.setCamera(
                MapCameraHelper.centeredCamera(at: coordinate, distance: distance, is3D: currentIs3D),
                animated: animated
            )
        }

        // MARK: - Content

        private func updatePerson(_ model: AppModel) {
            personTired = model.avatarTired
            personRiding = model.isRiding

            guard let coordinate = model.userCoordinate else {
                if let personAnnotation {
                    mapView.removeAnnotation(personAnnotation)
                }
                personAnnotation = nil
                personView = nil
                return
            }

            if let personAnnotation {
                personAnnotation.coordinate = coordinate
            } else {
                let annotation = PersonAnnotation(coordinate: coordinate)
                personAnnotation = annotation
                mapView.addAnnotation(annotation)
            }

            personView?.setTired(model.avatarTired)
            personView?.setRiding(model.isRiding)
            personView?.isHidden = model.isRiding
        }

        private func updateStop(_ stop: Stop?) {
            updateMarker(
                &stopAnnotation,
                coordinate: stop?.coordinate,
                title: stop?.name,
                isDestination: false
            )
        }

        private func updateDestination(place: RoutePlace?, trackedStop: Stop?) {
            if let place {
                updateMarker(
                    &destinationAnnotation,
                    coordinate: place.coordinate,
                    title: place.name,
                    isDestination: true
                )
            } else {
                updateMarker(
                    &destinationAnnotation,
                    coordinate: trackedStop?.coordinate,
                    title: trackedStop?.name,
                    isDestination: true
                )
            }
        }

        private func updateMarker(
            _ marker: inout StopAnnotation?,
            coordinate: CLLocationCoordinate2D?,
            title: String?,
            isDestination: Bool
        ) {
            guard let coordinate else {
                if let existing = marker {
                    mapView.removeAnnotation(existing)
                }
                marker = nil
                return
            }

            if let existing = marker {
                existing.coordinate = coordinate
                existing.title = title
            } else {
                let annotation = StopAnnotation(
                    coordinate: coordinate,
                    title: title ?? "Stop",
                    isDestination: isDestination
                )
                marker = annotation
                mapView.addAnnotation(annotation)
            }
        }

        private func updateRoute(direction: RouteDirection?, autoFit: Bool) {
            guard let direction else {
                if let routePolyline {
                    mapView.removeOverlay(routePolyline)
                }
                routePolyline = nil
                drawnDirectionID = nil
                return
            }

            guard direction.id != drawnDirectionID else { return }
            if let routePolyline {
                mapView.removeOverlay(routePolyline)
            }
            drawnDirectionID = direction.id

            guard direction.shape.count > 1 else { return }
            var coordinates = direction.shape
            let polyline = MKPolyline(coordinates: &coordinates, count: coordinates.count)
            routePolyline = polyline
            mapView.addOverlay(polyline)

            guard autoFit else { return }
            mapView.setVisibleMapRect(
                polyline.boundingMapRect,
                edgePadding: UIEdgeInsets(top: 110, left: 36, bottom: 300, right: 36),
                animated: true
            )
        }

        private func updateDirectionsOverlay(_ overlay: DirectionsOverlay?) {
            guard let overlay else {
                clearDirectionsOverlay()
                return
            }
            guard overlay.id != drawnOverlayID else { return }

            clearDirectionsOverlay()
            drawnOverlayID = overlay.id

            for segment in overlay.segments {
                guard segment.coordinates.count >= 2 else { continue }
                var coordinates = segment.coordinates
                let polyline = MKPolyline(coordinates: &coordinates, count: coordinates.count)
                overlayStyles[ObjectIdentifier(polyline)] = segment.style
                directionsPolylines.append(polyline)
                mapView.addOverlay(polyline)
            }
        }

        /// Frames the currently focused ride leg (and its followed vehicle),
        /// not the whole journey, so the camera advances to leg 2 with the
        /// focus instead of staying on the first leg.
        private func fitFocus(_ model: AppModel) {
            if model.selectedJourney != nil,
               let leg = model.focusedLeg,
               !leg.coordinates.isEmpty {
                var coordinates = leg.coordinates
                if let focusVehicleID = model.focusVehicleID,
                   let vehicle = model.vehicles.first(where: { $0.id == focusVehicleID }) {
                    coordinates.append(vehicle.coordinate)
                }
                fit(coordinates)
            } else if let overlay = model.directionsOverlay {
                fit(overlay.allCoordinates)
            } else if let place = model.pinnedPlace {
                fit([place.coordinate])
            }
        }

        private func clearDirectionsOverlay() {
            for polyline in directionsPolylines {
                overlayStyles.removeValue(forKey: ObjectIdentifier(polyline))
                mapView.removeOverlay(polyline)
            }
            directionsPolylines.removeAll()
            drawnOverlayID = nil
        }

        private func fit(_ coordinates: [CLLocationCoordinate2D]) {
            guard !coordinates.isEmpty else { return }

            if coordinates.count == 1, let only = coordinates.first {
                mapView.setRegion(
                    MKCoordinateRegion(center: only, latitudinalMeters: 1_600, longitudinalMeters: 1_600),
                    animated: true
                )
                return
            }

            var rect = MKMapRect.null
            for coordinate in coordinates {
                let point = MKMapPoint(coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
            }
            guard !rect.isNull else { return }

            if rect.size.width < 400 || rect.size.height < 400 {
                rect = rect.insetBy(dx: -400, dy: -400)
            }
            mapView.setVisibleMapRect(
                rect,
                edgePadding: UIEdgeInsets(top: 130, left: 40, bottom: 330, right: 40),
                animated: true
            )
        }

        private func syncVehicles(model: AppModel) {
            let liveIDs = Set(model.vehicles.map(\.id))

            let staleIDs = vehicleAnnotations.keys.filter { !liveIDs.contains($0) }
            for id in staleIDs {
                if let annotation = vehicleAnnotations.removeValue(forKey: id) {
                    mapView.removeAnnotation(annotation)
                }
            }

            for vehicle in model.vehicles {
                if let annotation = vehicleAnnotations[vehicle.id] {
                    annotation.coordinate = vehicle.coordinate
                } else if let route = model.store.route(at: vehicle.routeIndex) {
                    let annotation = VehicleAnnotation(
                        vehicleID: vehicle.id,
                        coordinate: vehicle.coordinate,
                        mode: route.mode,
                        routeShortName: route.shortName,
                        isRealtime: vehicle.isRealtime,
                        color: RouteColor.forRoute(route)
                    )
                    vehicleAnnotations[vehicle.id] = annotation
                    mapView.addAnnotation(annotation)
                }
            }

            refreshVehicleHighlight()
        }

        private func refreshVehicleHighlight() {
            for (id, annotation) in vehicleAnnotations {
                let view = mapView.view(for: annotation) as? VehicleAnnotationView
                view?.setHighlightedAsRider(isRiding && id == focusVehicleID)
            }
        }

        private func follow(_ coordinate: CLLocationCoordinate2D) {
            center(on: coordinate, distance: 800, animated: true)
        }

        @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began else { return }
            let point = gesture.location(in: mapView)
            let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
            let model = model
            Task { @MainActor in
                model?.dropPin(at: coordinate)
            }
        }

        // MARK: - MKMapViewDelegate

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let person = annotation as? PersonAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: PersonAnnotationView.reuseIdentifier) as? PersonAnnotationView)
                    ?? PersonAnnotationView(annotation: person, reuseIdentifier: PersonAnnotationView.reuseIdentifier)
                view.annotation = person
                view.setTired(personTired)
                view.setRiding(personRiding)
                view.isHidden = personRiding
                view.displayPriority = .required
                view.zPriority = .max
                personView = view
                return view
            }

            if let stop = annotation as? StopAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "StopAnnotationView") as? MKMarkerAnnotationView)
                    ?? MKMarkerAnnotationView(annotation: stop, reuseIdentifier: "StopAnnotationView")
                view.annotation = stop
                view.markerTintColor = stop.isDestination ? .systemGreen : .systemOrange
                view.glyphImage = UIImage(systemName: stop.isDestination ? "flag.checkered" : "figure.wave")
                view.displayPriority = .required
                view.zPriority = .defaultUnselected
                return view
            }

            if let vehicle = annotation as? VehicleAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: VehicleAnnotationView.reuseIdentifier) as? VehicleAnnotationView)
                    ?? VehicleAnnotationView(annotation: vehicle, reuseIdentifier: VehicleAnnotationView.reuseIdentifier)
                view.annotation = vehicle
                view.configure(
                    mode: vehicle.mode,
                    routeShortName: vehicle.routeShortName,
                    isRealtime: vehicle.isRealtime,
                    color: vehicle.color
                )
                view.setHighlightedAsRider(isRiding && vehicle.vehicleID == focusVehicleID)
                view.displayPriority = .required
                view.zPriority = .defaultUnselected
                return view
            }

            return nil
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)

                if let style = overlayStyles[ObjectIdentifier(polyline)] {
                    switch style {
                    case .car:
                        renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.9)
                        renderer.lineWidth = 6
                    case .walking(let approximate):
                        renderer.strokeColor = UIColor.systemGray.withAlphaComponent(approximate ? 0.55 : 0.9)
                        renderer.lineWidth = approximate ? 4 : 5
                        // Real street routes are solid (matching the map's
                        // walking path). Only a short fallback connector after
                        // MapKit retries fail is airy and dashed.
                        renderer.lineDashPattern = approximate ? [1, 10] : nil
                    case .cycling:
                        renderer.strokeColor = UIColor.systemGreen.withAlphaComponent(0.9)
                        renderer.lineWidth = 6
                    case let .transit(color, role):
                        let transitRenderer = TransitPolylineRenderer(polyline: polyline)
                        transitRenderer.role = role
                        switch role {
                        case .userLeg:
                            transitRenderer.strokeColor = color.uiColor
                            transitRenderer.lineWidth = 7
                        case .otherLeg:
                            transitRenderer.strokeColor = color.uiColor.withAlphaComponent(0.55)
                            transitRenderer.lineWidth = 5
                        case .fullLine:
                            transitRenderer.strokeColor = color.uiColor.withAlphaComponent(0.3)
                            transitRenderer.lineWidth = 4
                        }
                        transitRenderer.lineCap = .round
                        transitRenderer.lineJoin = .round
                        return transitRenderer
                    }
                } else {
                    renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.55)
                    renderer.lineWidth = 4
                }

                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}

