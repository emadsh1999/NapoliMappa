import SwiftUI
import MapKit
import CoreLocation

struct TransitMapView: UIViewRepresentable {
    @Bindable var model: AppModel
    let is3D: Bool
    let style: MapLayerOption
    /// False while the app is inactive/backgrounded: realistic elevation is
    /// downgraded to flat to save GPU and battery, then restored on return.
    var isActive: Bool = true
    /// Height of the bottom sheet currently covering the map, so the stop
    /// timing card never opens underneath it. Zero for the side-sheet layout.
    var cardBottomInset: CGFloat = 0
    /// Debug/UI-test viewport status (centre, pitch, heading, stop counts).
    var onStatusChange: ((String) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        context.coordinator.makeMapView()
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.onStatusChange = onStatusChange
        context.coordinator.update(
            with: model,
            is3D: is3D,
            style: style,
            isActive: isActive,
            cardBottomInset: cardBottomInset
        )
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        private let mapView = MKMapView()
        private let naplesCenter = CLLocationCoordinate2D(latitude: 40.8442, longitude: 14.2585)

        private var personAnnotation: PersonAnnotation?
        private weak var personView: PersonAnnotationView?
        private var personTired = false
        private var personRiding = false
        private var personSearching = false
        private var personHeading: CLLocationDirection?
        private var userAccuracyOverlay: MKCircle?

        private var stopAnnotation: StopAnnotation?
        private var destinationAnnotation: StopAnnotation?

        private var vehicleAnnotations: [String: VehicleAnnotation] = [:]
        private var focusVehicleID: String?
        private var isRiding = false

        private var didCenterOnUser = false
        private var lastRecenterToken = 0

        private var directionsPolylines: [MKPolyline] = []
        private var drawnOverlayID: String?
        private var overlayStyles: [ObjectIdentifier: OverlayStyle] = [:]
        private var lastFocusToken = 0

        // Station circles, bus stops, transfer labels and labels.
        private enum StopKey: Equatable {
            case station(Int)
            case bus(Int)
        }
        private var stationIndex: StationIndex?
        private var stopPlan: MapStopPlan = .empty
        private var hasBuiltStopPlan = false
        /// Cheap inputs that can change the stop plan. Live vehicles and the
        /// 1-second clock are deliberately absent so a refresh tick never
        /// rebuilds the plan or filters stations.
        private struct StopPlanInput: Equatable {
            let selectedRouteIndex: Int?
            let selectedDirectionID: String?
            let journeyID: String?
            let focusedLegID: String?
            let selectedStopIndex: Int?
            let trackedDestinationIndex: Int?
        }
        private var lastStopPlanInput: StopPlanInput?
        private var regionUpdateWorkItem: DispatchWorkItem?
        private var lastRegionSpan: Double?
        /// Numbering for every stop of the currently selected direction, keyed
        /// by stop index. Recomputed whenever the plan inputs change so a
        /// refresh tick never renumbers.
        private var busNumbering: [Int: BusStopNumbering] = [:]
        /// The stop timing callout, presented above the tapped stop/station
        /// marker and refreshed only while visible.
        private enum StopCardKey: Equatable {
            case bus(stopIndex: Int)
            case tram(stationIndex: Int)
        }
        private var stopCardHost: UIHostingController<StopTimingCardView>?
        private var stopCardKey: StopCardKey?
        private var stopCardTarget: StopTimingTarget?
        private var stopCardLeading: NSLayoutConstraint?
        private var stopCardTop: NSLayoutConstraint?
        private var stopCardWidth: NSLayoutConstraint?
        private var stopCardHeight: NSLayoutConstraint?
        private var cardBottomInset: CGFloat = 0
        private var stationAnnotations: [Int: StationAnnotation] = [:]
        private var busStopAnnotations: [Int: BusStopAnnotation] = [:]
        private var stopLabelAnnotations: [String: StopLabelAnnotation] = [:]
        private var transferAnnotations: [String: TransferWalkAnnotation] = [:]
        private var selectedStopKey: StopKey?
        private var lastFollowCoordinate: CLLocationCoordinate2D?
        private var lastFollowAt: Date?
        /// Follow mode during a followed trip: on when the trip starts, off
        /// when the rider pans/pinches the map, back on with Recenter.
        private var followsUserDuringTrip = false
        private var wasRiding = false

        private var compassButton: MKCompassButton?
        private var lastIs3D: Bool?
        private var lastStyle: MapLayerOption?
        private var currentIs3D = false
        var onStatusChange: ((String) -> Void)?
        private var lastPublishedStatus: String?
        #if DEBUG
        private var pendingDemoHeading: Double?
        private var pendingDemoRegion: MKCoordinateRegion?
        private let hidesDemoStopCard = ProcessInfo.processInfo.environment["DEMO_HIDE_STOP_CARD"] == "1"
        #endif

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

            // Tapping empty map space dismisses the stop-timing card. Taps that
            // land on an annotation are handled by didSelect/didDeselect, so
            // the gesture only fires for empty space (cancelsTouchesInView =
            // false keeps annotation selection working).
            let mapTap = UITapGestureRecognizer(
                target: self,
                action: #selector(handleMapTap(_:))
            )
            mapTap.cancelsTouchesInView = false
            mapTap.delaysTouchesBegan = false
            mapView.addGestureRecognizer(mapTap)
            mapTap.require(toFail: longPress)
            mapView.setRegion(
                MKCoordinateRegion(center: naplesCenter, latitudinalMeters: 5000, longitudinalMeters: 5000),
                animated: false
            )
            #if DEBUG
            if let rawHeading = ProcessInfo.processInfo.environment["DEMO_MAP_HEADING"],
               let heading = Double(rawHeading) {
                pendingDemoHeading = heading
            }
            if let rawCenter = ProcessInfo.processInfo.environment["DEMO_MAP_CENTER"] {
                let parts = rawCenter.split(separator: ",")
                if parts.count == 2,
                   let latitude = Double(parts[0]),
                   let longitude = Double(parts[1]) {
                    let span = ProcessInfo.processInfo.environment["DEMO_MAP_SPAN"].flatMap(Double.init) ?? 0.02
                    pendingDemoRegion = MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                        span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)
                    )
                }
            }
            #endif

            // Keep MapKit's native compass, but as our own adaptive button
            // outside the built-in chrome, so it matches the glass controls
            // and still resets north when tapped.
            let compass = MKCompassButton(mapView: mapView)
            compass.compassVisibility = .adaptive
            compass.translatesAutoresizingMaskIntoConstraints = false
            compass.accessibilityIdentifier = "map-compass"
            mapView.addSubview(compass)
            NSLayoutConstraint.activate([
                compass.leadingAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.leadingAnchor, constant: 16),
                compass.topAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.topAnchor, constant: 8)
            ])
            compassButton = compass

            return mapView
        }

        private weak var model: AppModel?

        func update(
            with model: AppModel,
            is3D: Bool,
            style: MapLayerOption,
            isActive: Bool,
            cardBottomInset: CGFloat = 0
        ) {
            self.model = model
            self.cardBottomInset = cardBottomInset
            let effectiveIs3D = is3D && isActive
            syncMapConfiguration(is3D: effectiveIs3D, style: style)
            #if DEBUG
            if let heading = pendingDemoHeading {
                pendingDemoHeading = nil
                // The first update runs before MapKit has attached the view to
                // a window, so apply the test heading on the next run loop.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let previous = self.mapView.camera
                    self.mapView.setCamera(
                        MapCameraHelper.centeredCamera(
                            at: previous.centerCoordinate,
                            distance: previous.centerCoordinateDistance,
                            heading: heading,
                            is3D: self.currentIs3D
                        ),
                        animated: false
                    )
                    self.publishStatus()
                }
            }
            if let region = pendingDemoRegion {
                pendingDemoRegion = nil
                // Same reason as the heading: the first update runs before the
                // map is attached to a window, so apply on the next run loop.
                DispatchQueue.main.async { [weak self] in
                    self?.mapView.setRegion(region, animated: false)
                }
            }
            #endif
            updatePerson(model)

            focusVehicleID = model.focusVehicleID
            isRiding = model.isRiding

            updateStop(model.selectedStop)
            updateDestination(place: model.pinnedPlace, trackedStop: model.trackedDestination)

            // Lines are drawn on demand only: idle has no transit polylines.
            let displayedOverlay = MapLineOverlayPlanner.overlay(
                selectedRouteIndex: model.selectedRouteIndex,
                selectedDirection: model.selectedDirection,
                store: model.store,
                directionsOverlay: model.directionsOverlay
            )
            let previousOverlayID = drawnOverlayID
            let overlayDidChange = previousOverlayID != displayedOverlay?.id

            // Overlays are added synchronously during updateUIView (matching
            // Round 10's updateRoute), then station/bus annotations.
            updateDirectionsOverlay(displayedOverlay)

            if model.mapFocusToken != lastFocusToken {
                lastFocusToken = model.mapFocusToken
                fitFocus(model)
            } else if overlayDidChange, !model.isRiding, let displayedOverlay {
                fitLine(displayedOverlay.allCoordinates)
            }

            // Station/bus annotations are added synchronously after overlays
            // and camera fit. Vehicle markers are deferred to avoid MapKit's
            // internal timer conflicting with addAnnotation during the fit.
            updateStationAnnotationsIfNeeded(model: model)
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      let model = self.model else { return }
                self.syncVehicles(model: model)
            }

            // Keep the stop-timing card in sync with the model's selected stop:
            // the Close button and taps on empty map space set
            // selectedStopIndex = nil, which dismisses the card here.
            syncStopCard(with: model)

            let recenterRequested = model.recenterToken != lastRecenterToken
            if recenterRequested {
                lastRecenterToken = model.recenterToken
                lastFollowCoordinate = nil
                lastFollowAt = nil
                didCenterOnUser = true
                if let user = userCenterCoordinate {
                    center(on: user, distance: 2_500, animated: true)
                }
            }

            followsUserDuringTrip = MapFollowPolicy.followsUserDuringTrip(
                isRiding: model.isRiding,
                wasRiding: wasRiding,
                recenterRequested: recenterRequested,
                followsUser: followsUserDuringTrip,
                userIsInteracting: isUserInteractingWithMap()
            )
            if model.isRiding, !wasRiding {
                // Starting a trip always resumes following the rider's
                // location, regardless of where the camera was before.
                lastFollowCoordinate = nil
                lastFollowAt = nil
            }
            wasRiding = model.isRiding

            if model.isRiding {
                if followsUserDuringTrip, let user = userCenterCoordinate {
                    // The camera follows the rider (not the vehicle) while a
                    // trip is active; Recenter re-enables it after panning.
                    follow(user)
                }
            } else {
                lastFollowCoordinate = nil
                lastFollowAt = nil
                if !recenterRequested,
                   let user = userCenterCoordinate,
                   !didCenterOnUser,
                   model.selectedDirection == nil,
                   model.directionsOverlay == nil,
                   model.pinnedPlace == nil {
                    didCenterOnUser = true
                    center(on: user, distance: 2_500, animated: true)
                }
            }
            publishStatus()
        }

        private func publishStatus() {
            guard let onStatusChange else { return }
            let camera = mapView.camera
            let user = self.model?.displayedUserCoordinate
            let base = String(
                format: "center=%.5f,%.5f heading=%.1f pitch=%.1f span=%.4f stations=%d busStops=%d overlays=%d labels=%d user=%.5f,%.5f walk=%d",
                camera.centerCoordinate.latitude,
                camera.centerCoordinate.longitude,
                camera.heading,
                camera.pitch,
                mapView.region.span.latitudeDelta,
                stationAnnotations.count,
                busStopAnnotations.count,
                directionsPolylines.count,
                stopLabelAnnotations.count,
                user?.latitude ?? 0,
                user?.longitude ?? 0,
                self.model?.searchedPlaceDistanceMeters ?? -1
            )
            let status = base
                + " marker=\(markerStatus)"
                + " follow=\(followsUserDuringTrip ? "user" : "off")"
            guard status != lastPublishedStatus else { return }
            lastPublishedStatus = status
            // Called from updateUIView as well as delegate callbacks; hop to
            // the next run loop so SwiftUI state is never mutated mid-update.
            DispatchQueue.main.async {
                onStatusChange(status)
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

        /// The user coordinate to centre the camera on: `nil` when the latest
        /// fix is valid but outside the Naples service area, so the map keeps
        /// the Naples default camera instead of dragging to the open ocean or
        /// an out-of-region fix.
        private var userCenterCoordinate: CLLocationCoordinate2D? {
            guard let coordinate = model?.displayedUserCoordinate,
                  LocationValidation.isWithinServiceArea(coordinate) else { return nil }
            return coordinate
        }

        private func center(on coordinate: CLLocationCoordinate2D, distance: CLLocationDistance, animated: Bool) {
            guard MapCameraHelper.isValidCoordinate(coordinate) else { return }
            mapView.setCamera(
                MapCameraHelper.centeredCamera(at: coordinate, distance: distance, is3D: currentIs3D),
                animated: animated
            )
        }


        // MARK: - Station annotations

        private func updateStationAnnotationsIfNeeded(model: AppModel) {
            let input = StopPlanInput(
                selectedRouteIndex: model.selectedRouteIndex,
                selectedDirectionID: model.selectedDirection?.id,
                journeyID: model.selectedJourney?.id,
                focusedLegID: model.focusedLegID,
                selectedStopIndex: model.selectedStopIndex,
                trackedDestinationIndex: model.trackedDestinationIndex
            )
            guard !hasBuiltStopPlan || input != lastStopPlanInput else { return }
            lastStopPlanInput = input
            updateStationAnnotations(model: model)
        }

        private func updateStationAnnotations(model: AppModel) {
            let interval = AppLog.mapSignposter.beginInterval("Update stop plan")
            defer { AppLog.mapSignposter.endInterval("Update stop plan", interval) }

            if stationIndex == nil {
                stationIndex = StationIndex(store: model.store)
                AppLog.map.debug(
                    "Built station index: \(self.stationIndex?.stations.count ?? 0, privacy: .public) rail stations"
                )
            }
            guard let index = stationIndex else { return }

            let plan = StopPlanBuilder.makePlan(
                index: index,
                store: model.store,
                selectedRouteIndex: model.selectedRouteIndex,
                selectedDirection: model.selectedDirection,
                journey: model.selectedJourney,
                focusedLegID: model.focusedLegID,
                selectedStopIndex: model.selectedStopIndex,
                trackedDestinationIndex: model.trackedDestinationIndex
            )
            // The plan depends only on the chosen line/journey and station,
            // never on the clock or live vehicles. A routine poll is a no-op.
            guard !hasBuiltStopPlan || plan != stopPlan else { return }
            hasBuiltStopPlan = true
            stopPlan = plan
            reconcileTransfers(plan.transfers)
            updateVisibleStopAnnotations(forceUpdate: true)
            AppLog.map.debug(
                "Stop plan: \(plan.stations.count, privacy: .public) rail entries, \(plan.busStops.count, privacy: .public) bus stops, \(plan.transfers.count, privacy: .public) transfer labels"
            )
        }

        private func reconcileTransfers(_ entries: [MapStopPlan.TransferEntry]) {
            let wantedIDs = Set(entries.map(\.id))
            for id in transferAnnotations.keys where !wantedIDs.contains(id) {
                if let annotation = transferAnnotations.removeValue(forKey: id) {
                    mapView.removeAnnotation(annotation)
                }
            }
            for entry in entries {
                let coordinate = CLLocationCoordinate2D(latitude: entry.latitude, longitude: entry.longitude)
                if let existing = transferAnnotations[entry.id] {
                    if existing.minutes != entry.minutes {
                        mapView.removeAnnotation(existing)
                        transferAnnotations.removeValue(forKey: entry.id)
                    } else {
                        existing.coordinate = coordinate
                        continue
                    }
                }
                let annotation = TransferWalkAnnotation(
                    id: entry.id,
                    coordinate: coordinate,
                    minutes: entry.minutes
                )
                transferAnnotations[entry.id] = annotation
                mapView.addAnnotation(annotation)
            }
        }

        // MARK: - Visible-region diffing

        /// Spatial diff: only annotations whose coordinates enter or leave the
        /// visible map rect and pass the current zoom importance threshold are
        /// added or removed. Existing annotations are restyled in place when
        /// the plan changes, so a vehicle poll never rebuilds the station layer.
        private func updateVisibleStopAnnotations(forceUpdate: Bool = false) {
            guard hasBuiltStopPlan, let index = stationIndex else { return }
            if let direction = model?.selectedDirection, direction.stopIndices.count >= 2 {
                busNumbering = BusStopNumbering.numbering(
                    for: direction.stopIndices,
                    boardingStopIndex: model?.selectedStopIndex,
                    alightingStopIndex: model?.trackedDestinationIndex
                )
            } else {
                busNumbering = [:]
            }
            let region = mapView.region
            let span = region.span.latitudeDelta
            lastRegionSpan = span
            let halfLat = region.span.latitudeDelta / 2
            let halfLon = region.span.longitudeDelta / 2
            let minLat = region.center.latitude - halfLat
            let maxLat = region.center.latitude + halfLat
            let minLon = region.center.longitude - halfLon
            let maxLon = region.center.longitude + halfLon
            let minimumScore = StationImportancePolicy.minimumScore(forLatitudinalDelta: span)

            let entriesByStation = Dictionary(
                uniqueKeysWithValues: stopPlan.stations.map { ($0.stationIndex, $0) }
            )
            let visibleStations: [MapStopPlan.StationEntry] = index.stationIndices(
                minLatitude: minLat,
                maxLatitude: maxLat,
                minLongitude: minLon,
                maxLongitude: maxLon
            ).compactMap { stationIndex in
                guard let entry = entriesByStation[stationIndex] else { return nil }
                let forced = entry.role == .boarding
                    || entry.role == .alighting
                    || entry.isSelected
                    || entry.isOnPickedRoute
                guard forced || entry.importance.score >= minimumScore else { return nil }
                return entry
            }

            let visibleBusStops = stopPlan.busStops.filter { entry in
                guard index.data.stops.indices.contains(entry.stopIndex) else { return false }
                let coordinate = index.data.stops[entry.stopIndex].coordinate
                guard coordinate.latitude >= minLat, coordinate.latitude <= maxLat,
                      coordinate.longitude >= minLon, coordinate.longitude <= maxLon else {
                    return false
                }
                // Outside stops stay faded at close zoom and disappear at
                // city/medium zoom unless the rider taps one explicitly.
                if entry.layer == .busFaded, selectedStopKey != .bus(entry.stopIndex), span > 0.03 {
                    return false
                }
                return true
            }
            let desiredStations = Set(visibleStations.map(\.stationIndex))
            let desiredBusStops = Set(visibleBusStops.map(\.stopIndex))

            let staleStations = stationAnnotations.keys.filter { !desiredStations.contains($0) }
            let staleBusStops = busStopAnnotations.keys.filter { !desiredBusStops.contains($0) }
            let newStations = desiredStations.filter { stationAnnotations[$0] == nil }.count
            let newBusStops = desiredBusStops.filter { busStopAnnotations[$0] == nil }.count
            let hasDiff = !staleStations.isEmpty || !staleBusStops.isEmpty || newStations > 0 || newBusStops > 0

            let interval = hasDiff ? AppLog.mapSignposter.beginInterval("Visible stop diff") : nil
            defer {
                if let interval {
                    AppLog.mapSignposter.endInterval("Visible stop diff", interval)
                }
            }

            for position in staleStations {
                if selectedStopKey == .station(position) { selectedStopKey = nil }
                if let annotation = stationAnnotations.removeValue(forKey: position) {
                    mapView.removeAnnotation(annotation)
                }
            }
            for stopIndex in staleBusStops {
                if selectedStopKey == .bus(stopIndex) { selectedStopKey = nil }
                if let annotation = busStopAnnotations.removeValue(forKey: stopIndex) {
                    mapView.removeAnnotation(annotation)
                }
            }

            for entry in visibleStations {
                guard index.stations.indices.contains(entry.stationIndex) else { continue }
                let station = index.stations[entry.stationIndex]
                let name = station.stopIndices
                    .compactMap { index.data.stops.indices.contains($0) ? index.data.stops[$0].name : nil }
                    .first ?? "Station"
                let lineNames = entry.lines.map(\.shortName)
                let subtitle = "\(entry.modeName) · \(lineNames.joined(separator: ", "))"

                if let annotation = stationAnnotations[entry.stationIndex] {
                    annotation.coordinate = station.coordinate
                    annotation.title = name
                    annotation.subtitle = subtitle
                    annotation.lines = entry.lines
                    annotation.ringColors = entry.ringColors
                    annotation.role = entry.role
                    annotation.isSelected = entry.isSelected
                    annotation.modeSymbol = entry.modeSymbol
                    annotation.modeName = entry.modeName
                    annotation.importance = entry.importance
                    if forceUpdate,
                       let view = mapView.view(for: annotation) as? StationBadgeView {
                        configure(stationBadge: annotation, view: view)
                    }
                } else {
                    let annotation = StationAnnotation(
                        coordinate: station.coordinate,
                        stationIndex: entry.stationIndex,
                        title: name,
                        subtitle: subtitle,
                        lines: entry.lines,
                        ringColors: entry.ringColors,
                        role: entry.role,
                        isSelected: entry.isSelected,
                        modeSymbol: entry.modeSymbol,
                        modeName: entry.modeName,
                        importance: entry.importance
                    )
                    stationAnnotations[entry.stationIndex] = annotation
                    mapView.addAnnotation(annotation)
                }
            }

            for entry in visibleBusStops {
                guard index.data.stops.indices.contains(entry.stopIndex) else { continue }
                let stop = index.data.stops[entry.stopIndex]
                let modeName = index.data.routes.indices.contains(entry.routeIndex)
                    ? index.data.routes[entry.routeIndex].mode.displayName
                    : "Bus"
                let subtitle = "\(modeName) \(entry.lineName)"

                if let annotation = busStopAnnotations[entry.stopIndex] {
                    annotation.coordinate = stop.coordinate
                    annotation.title = stop.name
                    annotation.subtitle = subtitle
                    annotation.layer = entry.layer
                    annotation.role = entry.role
                    annotation.color = entry.color
                    annotation.lineName = entry.lineName
                    if let numbering = busNumbering[entry.stopIndex] {
                        annotation.numberLabel = numbering.label
                        annotation.isFirstStop = numbering.isFirst
                        annotation.isLastStop = numbering.isLast
                    } else {
                        annotation.numberLabel = nil
                        annotation.isFirstStop = false
                        annotation.isLastStop = false
                    }
                    if forceUpdate,
                       let view = mapView.view(for: annotation) as? BusStopNumberedView {
                        configure(busNumbered: annotation, view: view)
                    }
                } else {
                    let numbering = busNumbering[entry.stopIndex]
                    let annotation = BusStopAnnotation(
                        coordinate: stop.coordinate,
                        stopIndex: entry.stopIndex,
                        routeIndex: entry.routeIndex,
                        title: stop.name,
                        subtitle: subtitle,
                        layer: entry.layer,
                        role: entry.role,
                        color: entry.color,
                        lineName: entry.lineName
                    )
                    annotation.numberLabel = numbering?.label
                    annotation.isFirstStop = numbering?.isFirst ?? false
                    annotation.isLastStop = numbering?.isLast ?? false
                    busStopAnnotations[entry.stopIndex] = annotation
                    mapView.addAnnotation(annotation)
                }
            }

            if hasDiff {
                AppLog.map.debug(
                    "Visible stop diff: +\(newStations, privacy: .public) stations, -\(staleStations.count, privacy: .public), +\(newBusStops, privacy: .public) bus, -\(staleBusStops.count, privacy: .public)"
                )
            }
            reconcileStopLabels(visibleStations: visibleStations, visibleBusStops: visibleBusStops, span: span)
            publishStatus()
            // Annotations are added lazily on the first region callback, after
            // SwiftUI's initial `update(with:)`; reconcile the stop card here
            // so an automatically selected stop opens its card once its marker
            // actually exists.
            if let model {
                syncStopCard(with: model)
            }
        }

        private func reconcileStopLabels(
            visibleStations: [MapStopPlan.StationEntry],
            visibleBusStops: [MapStopPlan.BusEntry],
            span: Double
        ) {
            guard let index = stationIndex else { return }
            let showsStationLabels = span <= 0.06
            let showsBusLabels = span <= 0.03

            var candidates: [MapLabelCandidate] = []
            var values: [String: (coordinate: CLLocationCoordinate2D, text: String, isKey: Bool, labelTop: CGFloat)] = [:]

            if showsStationLabels {
                for entry in visibleStations {
                    guard index.stations.indices.contains(entry.stationIndex) else { continue }
                    let station = index.stations[entry.stationIndex]
                    let name = station.stopIndices
                        .compactMap { index.data.stops.indices.contains($0) ? index.data.stops[$0].name : nil }
                        .first ?? "Station"
                    let emphasized = entry.role == .boarding
                        || entry.role == .alighting
                        || entry.isSelected
                        || selectedStopKey == .station(entry.stationIndex)
                    let isKey = emphasized || entry.importance.tier.rawValue >= StationImportance.Tier.interchange.rawValue
                    let id = "station-\(entry.stationIndex)"
                    let point = mapView.convert(station.coordinate, toPointTo: mapView)
                    let width = min(230, max(30, CGFloat(name.count) * 6.2 + 14))
                    // Start the label below the badge circle itself so its
                    // collision rect never overlaps (and hides) the badge.
                    var badgeDiameter: CGFloat
                    switch entry.importance.tier {
                    case .central: badgeDiameter = 40
                    case .interchange: badgeDiameter = 34
                    case .hub, .local: badgeDiameter = 28
                    }
                    if emphasized { badgeDiameter = max(badgeDiameter, 34) }
                    let labelTop = badgeDiameter / 2 + 4
                    let rect = CGRect(x: point.x - width / 2, y: point.y + labelTop, width: width, height: 20)
                    let roleBonus = entry.role.priority * 10
                    let priority = entry.importance.score + roleBonus + (isKey ? 30 : 0)
                    candidates.append(MapLabelCandidate(id: id, text: name, priority: priority, rect: rect))
                    values[id] = (station.coordinate, name, isKey, labelTop)
                }
            }
            if showsBusLabels {
                for entry in visibleBusStops {
                    guard index.data.stops.indices.contains(entry.stopIndex) else { continue }
                    let isTapped = selectedStopKey == .bus(entry.stopIndex)
                    guard entry.layer != .busFaded || isTapped else { continue }
                    let stop = index.data.stops[entry.stopIndex]
                    let id = "bus-\(entry.stopIndex)"
                    let point = mapView.convert(stop.coordinate, toPointTo: mapView)
                    let width = min(230, max(30, CGFloat(stop.name.count) * 6.2 + 14))
                    var badgeDiameter: CGFloat = entry.layer == .busLarge ? 34 : 28
                    if let numbering = busNumbering[entry.stopIndex],
                       numbering.isFirst || numbering.isLast {
                        badgeDiameter = 34
                    }
                    if isTapped { badgeDiameter = max(badgeDiameter, 34) }
                    let labelTop = badgeDiameter / 2 + 4
                    let rect = CGRect(x: point.x - width / 2, y: point.y + labelTop, width: width, height: 18)
                    let priority = entry.layer.priority * 30 + entry.role.priority * 10 + (isTapped ? 100 : 0)
                    candidates.append(MapLabelCandidate(id: id, text: stop.name, priority: priority, rect: rect))
                    values[id] = (stop.coordinate, stop.name, entry.layer == .busLarge || isTapped, labelTop)
                }
            }

            let visibleLabelIDs = MapLabelPlanner.visibleLabelIDs(from: candidates)
            let desired = values.filter { visibleLabelIDs.contains($0.key) }

            for id in stopLabelAnnotations.keys where desired[id] == nil {
                if let annotation = stopLabelAnnotations.removeValue(forKey: id) {
                    mapView.removeAnnotation(annotation)
                }
            }
            for (id, value) in desired {
                if let existing = stopLabelAnnotations[id] {
                    let changed = existing.text != value.text
                        || existing.isKey != value.isKey
                        || existing.offsetY != value.labelTop
                    existing.coordinate = value.coordinate
                    existing.text = value.text
                    existing.isKey = value.isKey
                    existing.offsetY = value.labelTop
                    if changed,
                       let view = mapView.view(for: existing) as? StopLabelView {
                        view.configure(text: value.text, isKey: value.isKey, offsetY: value.labelTop)
                    }
                } else {
                    let annotation = StopLabelAnnotation(
                        id: id,
                        coordinate: value.coordinate,
                        text: value.text,
                        isKey: value.isKey,
                        offsetY: value.labelTop
                    )
                    stopLabelAnnotations[id] = annotation
                    mapView.addAnnotation(annotation)
                }
            }
        }

        // MARK: - Stop view styling

        private func configure(stationBadge annotation: StationAnnotation, view: StationBadgeView) {
            let emphasized = annotation.role == .boarding
                || annotation.role == .alighting
                || annotation.isSelected
            var diameter: CGFloat
            switch annotation.importance.tier {
            case .central: diameter = 40
            case .interchange: diameter = 34
            case .hub, .local: diameter = 28
            }
            // Emphasised boarding/alighting/selected stops never fall below the
            // interchange size so they remain readable at any zoom.
            if emphasized { diameter = max(diameter, 34) }

            let fillColor: UIColor
            if let first = annotation.ringColors.first,
               annotation.ringColors.allSatisfy({ $0 == first }) {
                fillColor = first.uiColor
            } else {
                // Interchange: neutral blue-grey so no single line dominates.
                fillColor = StationBadgeView.interchangeFill
            }
            view.configure(
                fillColor: fillColor,
                diameter: diameter,
                symbol: annotation.modeSymbol,
                emphasized: emphasized
            )
            view.clusteringIdentifier = nil
            view.collisionMode = .circle
            view.canShowCallout = false
            view.displayPriority = (annotation.isTapped || emphasized)
                ? .required
                : (annotation.importance.tier >= .interchange ? .required : .defaultHigh)
            view.zPriority = annotation.isTapped
                ? .max
                : (emphasized ? .defaultSelected : .defaultUnselected)
            let lineText = annotation.lines.map(\.shortName).joined(separator: ", ")
            view.accessibilityLabel = "\(annotation.title ?? "Station"), \(annotation.modeName), \(lineText)"
            view.accessibilityTraits = .button
            view.isAccessibilityElement = true
        }

        private func configure(busNumbered annotation: BusStopAnnotation, view: BusStopNumberedView) {
            let lineColor = annotation.color.uiColor
            let emphasized = annotation.role == .boarding || annotation.role == .alighting
            let isOutside = annotation.role == .outside

            // Numbered stops never shrink: first/last at 34 pt, everything else
            // at a minimum of 28 pt. Decluttering hides whole markers instead.
            var diameter: CGFloat
            switch annotation.layer {
            case .busLarge: diameter = 34
            case .busMedium: diameter = 28
            case .busFaded: diameter = 28
            case .station: diameter = 28
            }
            if annotation.isFirstStop || annotation.isLastStop { diameter = 34 }
            if annotation.isTapped { diameter = max(diameter, 34) }

            let kind: BusStopNumberedView.Kind
            if emphasized { kind = .emphasized }
            else if isOutside { kind = .outside }
            else { kind = .normal }

            view.configure(
                numberLabel: annotation.numberLabel,
                lineColor: lineColor,
                diameter: diameter,
                kind: kind,
                isFirst: annotation.isFirstStop,
                isLast: annotation.isLastStop
            )
            view.clusteringIdentifier = nil
            view.collisionMode = .circle
            view.canShowCallout = false
            view.displayPriority = (annotation.isTapped || emphasized || annotation.layer == .busLarge)
                ? .required
                : (annotation.layer == .busFaded ? .defaultLow : .defaultHigh)
            view.zPriority = annotation.isTapped ? .max : .defaultUnselected
            let numberText = annotation.numberLabel.map { "\($0) · " } ?? ""
            view.accessibilityLabel = "\(numberText)\(annotation.title ?? "Stop"), \(annotation.subtitle ?? annotation.lineName)"
            view.accessibilityTraits = .button
            view.isAccessibilityElement = true
        }

        private func setTapped(_ tapped: Bool, for key: StopKey) {
            switch key {
            case .station(let position):
                guard let annotation = stationAnnotations[position] else { return }
                annotation.isTapped = tapped
                if let view = mapView.view(for: annotation) as? StationBadgeView {
                    configure(stationBadge: annotation, view: view)
                }
            case .bus(let stopIndex):
                guard let annotation = busStopAnnotations[stopIndex] else { return }
                annotation.isTapped = tapped
                if let view = mapView.view(for: annotation) as? BusStopNumberedView {
                    configure(busNumbered: annotation, view: view)
                }
            }
        }

        private func selectStop(_ key: StopKey?) {
            guard selectedStopKey != key else { return }
            if let old = selectedStopKey {
                setTapped(false, for: old)
            }
            selectedStopKey = key
            guard let model else { return }
            switch key {
            case .bus(let stopIndex):
                guard model.selectedRouteIndex != nil,
                      let coordinate = busStopAnnotations[stopIndex]?.coordinate else {
                    model.dismissStopCard()
                    hideStopCard()
                    return
                }
                model.selectedTramStationIndex = nil
                model.selectedStopIndex = stopIndex
                if let target = busStopCardTarget(model: model, stopIndex: stopIndex) {
                    showStopCard(key: .bus(stopIndex: stopIndex), target: target, coordinate: coordinate)
                }
            case .station(let stationPosition):
                // A tram station opens the same timing card as a bus stop,
                // scoped to the tram line(s) calling there. Metro, rail and
                // funicular stations keep the old dismiss-only behaviour.
                model.dismissStopCard()
                if let stations = stationIndex,
                   stations.stations.indices.contains(stationPosition),
                   !TramStationTimingResolver.options(
                       for: stations.stations[stationPosition],
                       store: model.store
                   ).isEmpty {
                    model.selectedTramStationIndex = stationPosition
                    syncStopCard(with: model)
                } else {
                    hideStopCard()
                }
            case .none:
                model.dismissStopCard()
                hideStopCard()
            }
        }

        /// Builds the card target for a numbered bus/trolleybus stop from the
        /// tracked surface line and direction.
        private func busStopCardTarget(model: AppModel, stopIndex: Int) -> StopTimingTarget? {
            guard let routeIndex = model.selectedRouteIndex,
                  let direction = model.selectedDirection else { return nil }
            return StopTimingTarget(
                stationIndex: nil,
                stopName: model.store.stop(at: stopIndex)?.name ?? "",
                options: [StopTimingOption(
                    routeIndex: routeIndex,
                    directionID: direction.id,
                    direction: direction.direction,
                    headsign: direction.headsign,
                    stopIndex: stopIndex
                )]
            )
        }

        /// Builds the card target for a tram station: every tram line calling
        /// there, with the rider's tracked tram line (if any) first.
        private func tramStationCardTarget(model: AppModel, stationPosition: Int) -> StopTimingTarget? {
            guard let stations = stationIndex,
                  stations.stations.indices.contains(stationPosition) else { return nil }
            let station = stations.stations[stationPosition]
            let options = TramStationTimingResolver.options(
                for: station,
                store: model.store,
                preferredRouteIndex: model.selectedRouteIndex,
                preferredDirectionID: model.selectedDirectionID
            )
            guard !options.isEmpty else { return nil }
            let name = station.stopIndices
                .compactMap { model.store.stops.indices.contains($0) ? model.store.stops[$0].name : nil }
                .first ?? "Station"
            return StopTimingTarget(
                stationIndex: stationPosition,
                stopName: name,
                options: options
            )
        }

        /// Shows, repositions or hides the stop-timing card so it always
        /// matches the model's selection and the currently rendered markers.
        /// While the marker layer has not been built yet (the first update
        /// runs before MapKit reports a usable region) an existing selection
        /// waits rather than being dismissed.
        private func syncStopCard(with model: AppModel) {
            #if DEBUG
            // DEMO_HIDE_STOP_CARD=1 suppresses the card for debug screenshots.
            if hidesDemoStopCard {
                hideStopCard()
                return
            }
            #endif

            // A tram station card takes precedence and does not need a tracked
            // surface line: the station's own tram lines supply the target.
            if let stationPosition = model.selectedTramStationIndex {
                if let coordinate = stationAnnotations[stationPosition]?.coordinate,
                   let target = tramStationCardTarget(model: model, stationPosition: stationPosition) {
                    showStopCard(key: .tram(stationIndex: stationPosition), target: target, coordinate: coordinate)
                } else if stopCardKey != nil
                            || (hasBuiltStopPlan && stationAnnotations[stationPosition] == nil) {
                    // Either the station scrolled out of the viewport, zoom
                    // hid it, or it is no longer part of the active journey.
                    hideStopCard()
                }
                return
            }

            guard let stopIndex = model.selectedStopIndex,
                  model.selectedRouteIndex != nil,
                  model.selectedDirection != nil else {
                hideStopCard()
                return
            }
            if let coordinate = busStopAnnotations[stopIndex]?.coordinate,
               let target = busStopCardTarget(model: model, stopIndex: stopIndex) {
                showStopCard(key: .bus(stopIndex: stopIndex), target: target, coordinate: coordinate)
            } else if stopCardKey != nil
                        || (hasBuiltStopPlan && !stopPlan.busStops.contains(where: { $0.stopIndex == stopIndex })) {
                // Either the marker scrolled out of the viewport or the stop
                // is no longer part of the active line/journey.
                hideStopCard()
            }
        }

        /// Presents the stop timing callout above the given marker. The card
        /// refreshes only while visible via its own `TimelineView`; the map's
        /// one-second tick never touches it.
        private func showStopCard(
            key: StopCardKey,
            target: StopTimingTarget,
            coordinate: CLLocationCoordinate2D
        ) {
            guard let model else { return }
            let card = StopTimingCardView(model: model, target: target) { [weak self] in
                guard let self,
                      let key = self.stopCardKey,
                      let coordinate = self.stopCardCoordinate(for: key) else { return }
                self.repositionStopCard(at: coordinate)
            }
            if let host = stopCardHost {
                if stopCardKey != key || stopCardTarget != target {
                    host.rootView = card
                }
                host.view.isHidden = false
            } else {
                let host = UIHostingController(rootView: card)
                // The card is positioned manually below the header and above
                // the bottom sheet; it must not inherit the map's safe area.
                host.safeAreaRegions = []
                host.view.backgroundColor = .clear
                host.view.translatesAutoresizingMaskIntoConstraints = false
                mapView.addSubview(host.view)
                let leading = host.view.leadingAnchor.constraint(equalTo: mapView.leadingAnchor)
                let top = host.view.topAnchor.constraint(equalTo: mapView.topAnchor)
                let width = host.view.widthAnchor.constraint(equalToConstant: 300)
                let height = host.view.heightAnchor.constraint(equalToConstant: 120)
                NSLayoutConstraint.activate([leading, top, width, height])
                stopCardLeading = leading
                stopCardTop = top
                stopCardWidth = width
                stopCardHeight = height
                stopCardHost = host
            }
            stopCardKey = key
            stopCardTarget = target
            repositionStopCard(at: coordinate)
        }

        private func hideStopCard() {
            stopCardKey = nil
            stopCardTarget = nil
            guard let host = stopCardHost else { return }
            NSLayoutConstraint.deactivate([
                stopCardLeading, stopCardTop, stopCardWidth, stopCardHeight
            ].compactMap { $0 })
            stopCardLeading = nil
            stopCardTop = nil
            stopCardWidth = nil
            stopCardHeight = nil
            host.view.isHidden = true
            host.removeFromParent()
            host.view.removeFromSuperview()
            stopCardHost = nil
        }

        /// Current on-screen coordinate of the marker the open card points at.
        private func stopCardCoordinate(for key: StopCardKey) -> CLLocationCoordinate2D? {
            switch key {
            case .bus(let stopIndex):
                return busStopAnnotations[stopIndex]?.coordinate
            case .tram(let stationPosition):
                return stationAnnotations[stationPosition]?.coordinate
            }
        }

        /// Positions the stop-timing card above the marker, clamped between
        /// the floating header controls and the bottom sheet so it can never
        /// render off-screen or underneath app chrome.
        private func repositionStopCard(at coordinate: CLLocationCoordinate2D) {
            guard let host = stopCardHost,
                  let view = host.view else { return }
            let point = mapView.convert(coordinate, toPointTo: mapView)
            let bounds = mapView.bounds
            let targetSize = view.sizeThatFits(CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
            let height = max(120, targetSize.height)
            let width = targetSize.width > 0 ? min(300, targetSize.width) : 300
            let padding: CGFloat = 10
            // The floating map controls sit below the window's top safe area
            // (the map itself ignores safe areas, so its own insets are zero),
            // and the bottom sheet covers `cardBottomInset`; keep the card
            // inside the part of the map the rider can actually see and tap.
            let safeTop = mapView.window?.safeAreaInsets.top ?? mapView.safeAreaInsets.top
            let topLimit = safeTop + 60
            let bottomLimit = max(topLimit + 140, bounds.height - cardBottomInset - padding)
            let markerGap: CGFloat = 26
            var originY = point.y - height - markerGap   // card above the marker
            if originY < topLimit {
                originY = topLimit
            }
            var originX = point.x - width / 2
            originX = max(padding, min(originX, bounds.width - width - padding))
            originY = max(topLimit, min(originY, bottomLimit - height))
            stopCardLeading?.constant = originX
            stopCardTop?.constant = originY
            stopCardWidth?.constant = width
            stopCardHeight?.constant = height
            view.setNeedsLayout()
        }

        // MARK: - Content

        private func updatePerson(_ model: AppModel) {
            personTired = model.avatarTired
            personRiding = model.isRiding
            personSearching = model.isSearchingForUserLocation
            personHeading = UserLocationPresentation.heading(from: model.userCourse)

            // Keep drawing the retained last known position while
            // `userCoordinate` is briefly nil, and only remove the marker when
            // there has never been a position.
            guard let coordinate = model.displayedUserCoordinate else {
                if let personAnnotation {
                    mapView.removeAnnotation(personAnnotation)
                }
                personAnnotation = nil
                personView = nil
                updateAccuracyCircle(center: nil, radius: nil)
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
            personView?.setSearching(personSearching)
            personView?.setHeading(personHeading)
            // The rider's avatar is never hidden, including while riding.
            personView?.isHidden = false
            updateAccuracyCircle(
                center: coordinate,
                radius: UserLocationPresentation.accuracyRadius(model.userHorizontalAccuracy)
            )
        }

        private var markerStatus: String {
            guard model?.displayedUserCoordinate != nil else { return "none" }
            guard let personView else { return "pending" }
            if personView.isHidden { return "hidden" }
            return personSearching ? "searching" : "visible"
        }

        /// Draws the latest horizontal accuracy around the avatar, keeping the
        /// circle beneath route overlays and labels.
        private func updateAccuracyCircle(
            center: CLLocationCoordinate2D?,
            radius: CLLocationDistance?
        ) {
            guard let center, let radius else {
                if let existing = userAccuracyOverlay {
                    mapView.removeOverlay(existing)
                    userAccuracyOverlay = nil
                }
                return
            }
            if let existing = userAccuracyOverlay {
                let moved = CLLocation(latitude: existing.coordinate.latitude, longitude: existing.coordinate.longitude)
                    .distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude))
                if moved < 1, abs(existing.radius - radius) < 0.5 {
                    return
                }
                mapView.removeOverlay(existing)
            }
            let circle = MKCircle(center: center, radius: radius)
            userAccuracyOverlay = circle
            mapView.insertOverlay(circle, at: 0, level: .aboveRoads)
        }

        /// True while a pan/pinch/rotate gesture is driving the map. MapKit
        /// attaches its recognizers to internal subviews, so walk the tree.
        private func isUserInteractingWithMap() -> Bool {
            func hasActiveGesture(in view: UIView) -> Bool {
                if view.gestureRecognizers?.contains(where: {
                    $0.state == .began || $0.state == .changed
                }) == true {
                    return true
                }
                return view.subviews.contains(where: hasActiveGesture)
            }
            return hasActiveGesture(in: mapView)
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

        private func updateDirectionsOverlay(_ overlay: DirectionsOverlay?) {
            guard let overlay else {
                clearDirectionsOverlay()
                return
            }
            // Stable ids make repeated ticks a no-op: overlays are only rebuilt
            // when the chosen line, journey or plan actually changes.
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

        /// Frames a freshly chosen line's shape with room for the top header
        /// and the bottom card, matching the previous single-line fit.
        private func fitLine(_ coordinates: [CLLocationCoordinate2D]) {
            let coordinates = coordinates.filter(MapCameraHelper.isValidCoordinate)
            guard !coordinates.isEmpty else { return }
            var rect = MKMapRect.null
            for coordinate in coordinates {
                let point = MKMapPoint(coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
            }
            guard !rect.isNull else { return }
            mapView.setVisibleMapRect(
                rect,
                edgePadding: UIEdgeInsets(top: 110, left: 36, bottom: 300, right: 36),
                animated: false
            )
        }

        private func fit(_ coordinates: [CLLocationCoordinate2D]) {
            let coordinates = coordinates.filter(MapCameraHelper.isValidCoordinate)
            guard !coordinates.isEmpty else { return }

            if coordinates.count == 1, let only = coordinates.first {
                mapView.setRegion(
                    MKCoordinateRegion(center: only, latitudinalMeters: 1_600, longitudinalMeters: 1_600),
                    animated: false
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
                animated: false
            )
        }

        private func syncVehicles(model: AppModel) {
            let displayed = JourneyMapScope.vehicles(model.vehicles, for: model.selectedJourney)
            let liveIDs = Set(displayed.map(\.id))

            let staleIDs = vehicleAnnotations.keys.filter { !liveIDs.contains($0) }
            for id in staleIDs {
                if let annotation = vehicleAnnotations.removeValue(forKey: id) {
                    mapView.removeAnnotation(annotation)
                }
            }

            for vehicle in displayed {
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
            let followedID = UserLocationPresentation.followedVehicleID(
                focusVehicleID: focusVehicleID,
                isRiding: isRiding
            )
            for (id, annotation) in vehicleAnnotations {
                let view = mapView.view(for: annotation) as? VehicleAnnotationView
                view?.setHighlightedAsRider(id == followedID)
            }
        }

        private func follow(_ coordinate: CLLocationCoordinate2D) {
            guard MapCameraHelper.isValidCoordinate(coordinate) else { return }
            let now = Date()
            if let lastCoordinate = lastFollowCoordinate {
                let moved = CLLocation(latitude: lastCoordinate.latitude, longitude: lastCoordinate.longitude)
                    .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
                let elapsed = now.timeIntervalSince(lastFollowAt ?? .distantPast)
                // Re-centre only after a real move and at most every 2.5 s.
                // Copying the camera preserves the rider's zoom and 3D pitch.
                guard moved >= 6, elapsed >= 2.5 else { return }
            }
            lastFollowCoordinate = coordinate
            lastFollowAt = now
            mapView.setCamera(
                MapCameraHelper.camera(from: mapView.camera, centeredAt: coordinate),
                animated: true
            )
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

        /// Dismisses the stop-timing card when the rider taps empty map space.
        /// Taps on an annotation are left to didSelect/didDeselect, so we only
        /// clear the selection when the tap lands on nothing.
        @objc private func handleMapTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended,
                  let model,
                  stopCardKey != nil else { return }
            let point = gesture.location(in: mapView)
            let hitAnnotation = allMapAnnotations.contains(where: { annotation in
                let p = mapView.convert(annotation.coordinate, toPointTo: mapView)
                return hypot(p.x - point.x, p.y - point.y) < 28
            })
            if !hitAnnotation {
                model.dismissStopCard()
            }
        }

        /// Every annotation currently on the map, used to decide whether a map
        // tap hit an annotation or empty space.
        private var allMapAnnotations: [MKAnnotation] {
            var result: [MKAnnotation] = []
            result.append(contentsOf: stationAnnotations.values.map { $0 as MKAnnotation })
            result.append(contentsOf: busStopAnnotations.values.map { $0 as MKAnnotation })
            if let personAnnotation { result.append(personAnnotation) }
            result.append(contentsOf: vehicleAnnotations.values.map { $0 as MKAnnotation })
            result.append(contentsOf: stopLabelAnnotations.values.map { $0 as MKAnnotation })
            result.append(contentsOf: transferAnnotations.values.map { $0 as MKAnnotation })
            return result
        }

        // MARK: - Map interaction

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard followsUserDuringTrip, isUserInteractingWithMap() else { return }
            followsUserDuringTrip = false
            publishStatus()
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            publishStatus()
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            // Panning and pinch-zoom fire this on every frame. While a diff is
            // already queued, ignore frames instead of allocating/cancelling a
            // work item per frame; resolution stays about 150 ms.
            guard regionUpdateWorkItem == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.regionUpdateWorkItem = nil
                self.updateVisibleStopAnnotations()
                if let key = self.stopCardKey,
                   let coordinate = self.stopCardCoordinate(for: key) {
                    self.repositionStopCard(at: coordinate)
                }
            }
            regionUpdateWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }

        /// A fitted region resets the camera pitch on MapKit. Re-apply the
        /// rider's chosen 3D pitch once the fit settles so fitting, following
        /// and 3D never fight each other.
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            if MapCameraHelper.needsPitchRestore(currentPitch: mapView.camera.pitch, is3D: currentIs3D) {
                // A fit/region change flattened the camera; restore only the
                // chosen 3D pitch, keeping the fitted centre and zoom.
                mapView.setCamera(
                    MapCameraHelper.camera(from: mapView.camera, is3D: true),
                    animated: false
                )
            }
            publishStatus()
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let cluster = view.annotation as? MKClusterAnnotation {
                let coordinates = cluster.memberAnnotations.map(\.coordinate)
                if !coordinates.isEmpty {
                    fit(coordinates)
                }
                mapView.deselectAnnotation(cluster, animated: false)
                return
            }
            if let station = view.annotation as? StationAnnotation {
                selectStop(.station(station.stationIndex))
            } else if let busStop = view.annotation as? BusStopAnnotation {
                selectStop(.bus(busStop.stopIndex))
            }
        }

        func mapView(_ mapView: MKMapView, didDeselect view: MKAnnotationView) {
            if let station = view.annotation as? StationAnnotation,
               selectedStopKey == .station(station.stationIndex) {
                selectStop(nil)
            } else if let busStop = view.annotation as? BusStopAnnotation,
                      selectedStopKey == .bus(busStop.stopIndex) {
                selectStop(nil)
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
                view.setSearching(personSearching)
                view.setHeading(personHeading)
                view.isHidden = false
                view.displayPriority = .required
                // Annotations draw above route overlays; labels use
                // .defaultSelected so they sit above the person marker.
                view.zPriority = .defaultUnselected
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

            if let cluster = annotation as? MKClusterAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: StationClusterView.reuseIdentifier) as? StationClusterView)
                    ?? StationClusterView(annotation: cluster, reuseIdentifier: StationClusterView.reuseIdentifier)
                view.annotation = cluster
                view.configure(count: cluster.memberAnnotations.count, title: cluster.title)
                view.displayPriority = .required
                view.zPriority = .defaultUnselected
                return view
            }

            if let station = annotation as? StationAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: StationBadgeView.reuseIdentifier) as? StationBadgeView)
                    ?? StationBadgeView(annotation: station, reuseIdentifier: StationBadgeView.reuseIdentifier)
                view.annotation = station
                configure(stationBadge: station, view: view)
                return view
            }

            if let busStop = annotation as? BusStopAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: BusStopNumberedView.reuseIdentifier) as? BusStopNumberedView)
                    ?? BusStopNumberedView(annotation: busStop, reuseIdentifier: BusStopNumberedView.reuseIdentifier)
                view.annotation = busStop
                configure(busNumbered: busStop, view: view)
                return view
            }

            if let label = annotation as? StopLabelAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: StopLabelView.reuseIdentifier) as? StopLabelView)
                    ?? StopLabelView(annotation: label, reuseIdentifier: StopLabelView.reuseIdentifier)
                view.annotation = label
                view.configure(text: label.text, isKey: label.isKey, offsetY: label.offsetY)
                // Stop labels stay above the person marker and vehicle icons.
                view.zPriority = .defaultSelected
                return view
            }

            if let transfer = annotation as? TransferWalkAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: TransferWalkAnnotationView.reuseIdentifier) as? TransferWalkAnnotationView)
                    ?? TransferWalkAnnotationView(annotation: transfer, reuseIdentifier: TransferWalkAnnotationView.reuseIdentifier)
                view.annotation = transfer
                view.configure(minutes: transfer.minutes)
                return view
            }

            if let vehicle = annotation as? VehicleAnnotation {
                let view = (mapView.dequeueReusableAnnotationView(withIdentifier: VehicleAnnotationView.reuseIdentifier) as? VehicleAnnotationView)
                    ?? VehicleAnnotationView(annotation: vehicle, reuseIdentifier: VehicleAnnotationView.reuseIdentifier)
                view.annotation = vehicle
                let followedID = UserLocationPresentation.followedVehicleID(
                    focusVehicleID: focusVehicleID,
                    isRiding: isRiding
                )
                view.configure(
                    mode: vehicle.mode,
                    routeShortName: vehicle.routeShortName,
                    isRealtime: vehicle.isRealtime,
                    color: vehicle.color
                )
                view.setHighlightedAsRider(vehicle.vehicleID == followedID)
                view.accessibilityIdentifier = "map-vehicle-\(vehicle.vehicleID)"
                view.displayPriority = .required
                view.zPriority = .defaultUnselected
                return view
            }

            return nil
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let circle = overlay as? MKCircle {
                let renderer = MKCircleRenderer(circle: circle)
                let accent = personRiding
                    ? UIColor.systemGreen
                    : (personSearching ? UIColor.systemGray : UIColor.systemBlue)
                renderer.fillColor = accent.withAlphaComponent(0.12)
                renderer.strokeColor = accent.withAlphaComponent(0.36)
                renderer.lineWidth = 1
                return renderer
            }
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)

                if let style = overlayStyles[ObjectIdentifier(polyline)] {
                    switch style {
                    case .car:
                        renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.9)
                        renderer.lineWidth = 6
                    case .walking(let approximate):
                        // Every walking leg is dashed in a distinct walking
                        // colour. A real street route uses a firmer teal dash;
                        // the straight fallback after MapKit fails is a
                        // lighter dotted line, labelled approximate in the UI.
                        let base = approximate ? UIColor.systemGray : UIColor.systemTeal
                        renderer.strokeColor = base.withAlphaComponent(approximate ? 0.65 : 0.95)
                        renderer.lineWidth = approximate ? 4 : 5
                        renderer.lineDashPattern = OverlayStyle.walkingDashPattern(approximate: approximate)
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

