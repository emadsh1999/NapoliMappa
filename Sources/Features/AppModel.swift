import Foundation
import Observation
import CoreLocation
import UserNotifications
import WidgetKit

enum LocationState: Equatable {
    case idle
    case requesting
    case live
    case demo
    case denied
    case unavailable
}

enum FeedStatus: Equatable {
    case none
    case connecting
    case live(Date)
    case timetable
    case error
}

/// How far the rider is from their alighting stop while following a bus.
struct RideProgress {
    let stopsRemaining: Int
    let nextStopName: String?
    let minutesRemaining: Int?
}

struct LiveVehicle: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let bearing: Double?
    let routeIndex: Int
    let direction: Int
    let trip: TripSchedule?
    let label: String?
    let isRealtime: Bool
    /// GTFS-RT `current_stop_sequence`, 1-based, when the feed publishes it.
    let currentStopSequence: Int?
}

@MainActor
@Observable
final class AppModel {
    /// The app's single live model. `MapScreen`'s initializer can run many
    /// times while SwiftUI builds and updates the root view; creating a fresh
    /// model (store, location provider, reminder scheduler, recents) on every
    /// init wasted work and could re-apply launch flags after the user acted.
    static let shared = AppModel()

    private static var didApplyLaunchReset = false

    let store: TransitStore
    let history = TravelHistory()
    let personalisation = PersonalisationService()
    /// View models that own the search, recent-search, saved-place and map
    /// control state. `MapScreen` injects them into the environment; the
    /// planner still reads the saved list from here.
    let searchModel: SearchViewModel
    let savedPlacesModel: SavedPlacesViewModel
    let mapControlsModel: MapControlsModel

    var scorer: PreferenceScorer { personalisation.scorer }
    var decisions: DecisionLog { personalisation.decisions }
    var savedPlaces: [SavedPlace] { savedPlacesModel.places }
    var isShowingSettings = false
    /// Bumped by `PersonalisationService` whenever the decision log or
    /// personalisation settings change. The other personalisation getters read
    /// this value so Observation registers a dependency for SwiftUI.
    var personalisationRevision: Int { personalisation.revision }

    var dataFreshness: TransitFreshness {
        TransitFreshness(generated: store.generated, serviceEnd: store.serviceEnd)
    }

    /// Latest accepted location fix. Setting it also remembers the position so
    /// the marker can stay on the last known spot if a fix briefly disappears.
    var userCoordinate: CLLocationCoordinate2D? {
        get { rawUserCoordinate }
        set {
            rawUserCoordinate = newValue
            if let newValue {
                retainedUserCoordinate = newValue
            }
        }
    }
    private var rawUserCoordinate: CLLocationCoordinate2D?
    /// Last position the app actually knows, retained while `userCoordinate`
    /// is briefly nil (for example between updates).
    private(set) var retainedUserCoordinate: CLLocationCoordinate2D?
    /// Latest fix metrics used by the marker's accuracy circle and heading cone.
    private(set) var userHorizontalAccuracy: CLLocationDistance?
    private(set) var userCourse: CLLocationDirection?
    var locationState: LocationState = .idle
    var recenterToken = 0

    /// Coordinate the person marker should draw: the live fix when present,
    /// otherwise the retained last known position.
    var displayedUserCoordinate: CLLocationCoordinate2D? {
        UserLocationPresentation.displayedCoordinate(
            fix: userCoordinate,
            lastKnown: retainedUserCoordinate
        )
    }

    /// True while the retained position is shown and the app is waiting for a
    /// fresh fix again.
    var isSearchingForUserLocation: Bool {
        UserLocationPresentation.isSearching(
            fix: userCoordinate,
            lastKnown: retainedUserCoordinate
        )
    }

    var selectedRouteIndex: Int?
    var selectedDirectionID: String?
    var selectedStopIndex: Int?
    var trackedDestinationIndex: Int?
    var vehicles: [LiveVehicle] = []
    var feedStatus: FeedStatus = .none
    var lastFeedUpdate: Date?
    var nextArrivalDate: Date?
    var isWaiting = false
    var avatarTired = false
    var isRiding = false
    var focusVehicleID: String?
    var isShowingPicker = false
    var debugDestinationIndex: Int?
    var now = Date()

    // MARK: Directions
    /// A place the user picked from search. It is pinned on the map and shown
    /// as a place card until they ask for directions.
    var searchedPlace: RoutePlace?
    /// The place directions are currently computed for.
    var destinationPlace: RoutePlace?
    var directionsMode: TravelMode = .transit
    var isShowingDirections = false
    var transitJourneys: [TransitJourney] = []
    var routePlans: [RoutePlan] = []
    var selectedJourney: TransitJourney?
    var selectedRoutePlan: RoutePlan?
    /// The ride leg currently in focus: driven automatically by `tripProgress`
    /// while a trip is followed, or by a manual tap until the next automatic
    /// phase/leg change wins again.
    var focusedLegID: String?
    /// Current-leg progress for the followed journey, mirrored from
    /// `tripNavigator` for the Live Activity, watch and reminder planner.
    private(set) var tripProgress: TripProgress?
    /// Full navigation state machine for the active trip: location- and
    /// vehicle-driven phase, real walking steps, off-route and missed-bus
    /// state, and the arrival end state.
    private(set) var tripNavigator: TripNavigator?
    /// The compact navigation card's current and next instruction for this
    /// tick. Pure output of `TripNavigator`.
    private(set) var navigationInstruction: TripNavigationInstruction?
    var directionsOverlay: DirectionsOverlay?
    var isPlanningDirections = false
    var directionsError: String?
    var mapFocusToken = 0
    var lastRouteLoadID: String?
    /// True while MapKit walking geometry for the selected journey is being
    /// resolved. The overlay shows the ride segments and the UI shows a small
    /// progress state instead of a straight-line placeholder.
    private(set) var isLoadingWalkingRoutes = false
    private(set) var unavailableWalkingLegIDs: Set<String> = []
    private(set) var resolvedWalkingRoutes: [String: WalkingRoute] = [:]
    @ObservationIgnored private var journeyRouteIndex: Int?
    @ObservationIgnored private var scheduledTransitJourneys: [TransitJourney] = []
    @ObservationIgnored private var transitPlanGeneratedAt: Date?
    @ObservationIgnored private var pendingDemoJourneyRoute: String?
    @ObservationIgnored private let requestGate = LatestRequestGate()
    @ObservationIgnored private var walkingRefinementToken = UUID()
    @ObservationIgnored private var walkingRerouteTask: Task<Void, Never>?
    @ObservationIgnored private var lastWalkingRerouteAt: Date?
    /// Last content written to the App Group widget payload; compared so
    /// routine refreshes never spend widget reload budget on identical data.
    @ObservationIgnored private var lastPublishedWidgetPayload: WidgetPayload?
    /// Real MapKit routes already resolved per journey, keyed by journey id and
    /// leg id. Re-ranking and re-previewing reuse these instead of falling back
    /// to the planner's straight-line estimates.
    @ObservationIgnored private var walkingRouteCache: [String: [String: WalkingRoute]] = [:]
    /// Manual tap focus. Cleared as soon as `TripProgress` changes phase or leg
    /// so automatic changes win again.
    @ObservationIgnored private var manualFocusedLegID: String?
    /// Last automatic progress key whose leg was pushed to the focus fields.
    @ObservationIgnored private var lastAutomaticProgressKey: String?
    /// Monotonic revision embedded in `DirectionsOverlay.id` so the map redraws
    /// when walk geometry or the focused leg changes.
    @ObservationIgnored private var overlayRevision = 0

    private let locationProvider = LocationProvider()
    private let watchSession: PhoneWatchSession
    private let trip: TripCoordinator
    private let realtime: RealtimeCoordinator
    @ObservationIgnored private var lastFocusVehicle: LiveVehicle?
    @ObservationIgnored private var focusMissingSince: Date?

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshCadence: RefreshCadence = .idle
    @ObservationIgnored private var isSceneActive = true
    @ObservationIgnored private var waitingTask: Task<Void, Never>?
    @ObservationIgnored private var directionsTask: Task<Void, Never>?
    @ObservationIgnored private var locationRequestedAt: Date?
    @ObservationIgnored private var lastDirectionsPlanOrigin: CLLocationCoordinate2D?
    @ObservationIgnored private var lastLocationReplanAt: Date?

    /// Settings > Notifications. Defaults to on, but permission is only
    /// requested the first time the rider explicitly follows a trip.
    var tripRemindersEnabled: Bool { trip.remindersEnabled }

    @ObservationIgnored private var demoBaseDate: Date?
    @ObservationIgnored private var demoBaseWall: Date?
    @ObservationIgnored private var didAutoBoard = false
    /// Wall-clock start of the followed trip, compared with the Live Activity
    /// "End trip" intent request so an old request cannot end a newer trip.
    @ObservationIgnored private var rideStartedWall: Date?

    private let tiredAfter: TimeInterval = 8

    init(
        preview: Bool = false,
        recentSearches: RecentSearchesStore? = nil,
        savedPlacesModel: SavedPlacesViewModel? = nil,
        mapControlsModel: MapControlsModel? = nil,
        reminderCenter: TripReminderCenter? = nil,
        realtime: RealtimeCoordinator? = nil
    ) {
        let transitStore = TransitStore.shared
        store = transitStore
        let watch = PhoneWatchSession()
        self.watchSession = watch
        self.trip = TripCoordinator(
            reminders: TripReminderScheduler(center: reminderCenter ?? SystemTripReminderCenter()),
            liveActivity: TripLiveActivityController(),
            watchSession: watch
        )
        self.realtime = realtime ?? RealtimeCoordinator()
        if ProcessInfo.processInfo.environment["DEMO_RESET_SAVED_PLACES"] == "1" {
            // Debug/UI-test harness: start the saved-place flow from empty.
            SavedPlaceStorage.save([], to: SavedPlacesStore.sharedDefaults)
        }
        searchModel = SearchViewModel(store: transitStore, recents: recentSearches)
        let savedModel = savedPlacesModel ?? SavedPlacesViewModel(store: transitStore)
        self.savedPlacesModel = savedModel
        if ProcessInfo.processInfo.environment["DEMO_RESET_MAP_CONTROLS"] == "1" {
            // Debug/UI-test harness: start every test from a flat standard map.
            UserDefaults.standard.removeObject(forKey: StorageKey.mapIs3D)
            UserDefaults.standard.removeObject(forKey: StorageKey.mapStyle)
        }
        self.mapControlsModel = mapControlsModel ?? MapControlsModel()
        savedModel.onPlacesChanged = { [weak self] places in
            guard let self else { return }
            self.watchSession.publish(savedPlaces: places)
            self.publishWidgetPayload()
        }
        personalisation.onTrainingCompleted = { [weak self] in
            self?.rerankTransitJourneys()
        }

        let launchEnvironment = ProcessInfo.processInfo.environment
        if !preview, !Self.didApplyLaunchReset {
            // Debug/UI-test harness flags apply only once per process, before
            // the rider (or a UI test) starts changing state.
            Self.didApplyLaunchReset = true
            if launchEnvironment["DEMO_RESET_RECENTS"] == "1" {
                searchModel.clearRecents()
            }
            if launchEnvironment["DEMO_SEED_SAVED_PLACES"] == "1" {
                seedDemoSavedPlaces()
            }
            if launchEnvironment["DEMO_SAVED_LIST"] == "1" {
                savedModel.open()
            }
        }

        if preview || ProcessInfo.processInfo.environment["DEMO_PREVIEW"] == "1" {
            configurePreview()
            return
        }

        configureDemoClock()

        watchSession.onRouteRequest = { [weak self] request, reply in
            Task { @MainActor in
                guard let self else {
                    reply(false)
                    return
                }
                guard (-90...90).contains(request.latitude),
                      (-180...180).contains(request.longitude) else {
                    reply(false)
                    return
                }
                // Prefer the phone's saved record so a renamed place keeps its
                // stable GTFS id. A place deleted since the last sync still
                // routes by the coordinates the watch sent.
                let saved = self.savedPlaces.first { $0.id == request.placeID }
                    ?? SavedPlace(
                        id: request.placeID,
                        name: request.name,
                        subtitle: request.subtitle,
                        latitude: request.latitude,
                        longitude: request.longitude
                    )
                self.route(to: saved)
                reply(true)
            }
        }
        watchSession.activate()
        watchSession.publish(savedPlaces: savedPlaces)

        locationProvider.onUpdate = { [weak self] location in
            Task { @MainActor in
                guard let self else { return }
                self.locationDidChange(location)
            }
        }

        locationProvider.onAuthorization = { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                switch status {
                case .authorizedWhenInUse, .authorizedAlways:
                    if self.locationState == .denied || self.locationState == .idle {
                        self.locationState = .requesting
                        self.locationRequestedAt = Date()
                    }
                case .denied, .restricted:
                    self.locationState = .denied
                case .notDetermined:
                    break
                @unknown default:
                    break
                }
            }
        }

        locationProvider.onFailure = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.userCoordinate == nil {
                    self.locationState = .unavailable
                }
            }
        }

        if ProcessInfo.processInfo.environment["SKIP_LOCATION"] == "1" {
            // Debug/testing fallback: stand near Piazza Dante.
            userCoordinate = CLLocationCoordinate2D(latitude: 40.8437, longitude: 14.2527)
            userHorizontalAccuracy = 35
            locationState = .demo
        } else {
            locationState = .requesting
            locationRequestedAt = Date()
            locationProvider.start()
        }

        applyDebugFlags()
        refresh()

        if ProcessInfo.processInfo.environment["DEMO_TIRED"] == "1" {
            isWaiting = true
            avatarTired = true
        }

        if ProcessInfo.processInfo.environment["DEMO_RIDING"] == "1" {
            toggleRiding()
        }

        // On launch, always write fresh saved places, departures, location and
        // trip state to the App Group and reload all widget timelines.
        publishWidgetPayload(force: true)
    }

    // MARK: - Location

    var hasLocationFix: Bool {
        locationState == .live || locationState == .demo
    }

    func recenterOnUser() {
        guard displayedUserCoordinate != nil else { return }
        if userCoordinate != nil {
            locationProvider.refreshIdleLocation()
        }
        recenterToken &+= 1
    }

    /// Called by `MapScreen` when the scene phase changes. Leaving the
    /// foreground stops the model clock and realtime polling unless a trip is
    /// being followed; returning refreshes once and takes a fresh coarse fix.
    func setSceneActive(_ active: Bool) {
        guard isSceneActive != active else { return }
        isSceneActive = active
        if active {
            updateLocationTracking()
            locationProvider.refreshIdleLocation()
            refresh()
        } else {
            // Background: never keep foreground-only tracking alive. A
            // followed trip keeps its own background tracking until it ends.
            locationProvider.setForegroundTracking(false, requestIdleFix: false)
            updateRefreshLoop()
        }
    }

    /// True while the user is looking at a route, directions or a place card
    /// that benefits from a fresh foreground position (dot, walking estimate).
    private var hasRouteContext: Bool {
        selectedRouteIndex != nil
            || selectedRoutePlan != nil
            || !routePlans.isEmpty
            || selectedJourney != nil
            || directionsOverlay != nil
            || isPlanningDirections
            || isShowingDirections
            || searchedPlace != nil
            || destinationPlace != nil
    }

    private func updateLocationTracking() {
        let wants = isSceneActive && hasRouteContext
        locationProvider.setForegroundTracking(wants, requestIdleFix: isSceneActive)
    }

    /// Called for every accepted location fix. The dot is driven by
    /// `userCoordinate`; an open route/directions/place card also refreshes its
    /// walking distance (and re-plans after a meaningful move) while the app is
    /// in the foreground. Nothing here starts background location.
    private func locationDidChange(_ location: CLLocation) {
        userCoordinate = location.coordinate
        userHorizontalAccuracy = location.horizontalAccuracy
        userCourse = UserLocationPresentation.heading(from: location.course)
        locationState = .live
        let movedSignificantly = SharedLocationStore.record(location)
        if movedSignificantly
            || lastPublishedWidgetPayload == nil
            || lastPublishedWidgetPayload?.lastKnownLocation == nil {
            publishWidgetPayload()
        }
        guard isSceneActive else { return }
        if isRiding {
            refresh()
            return
        }
        guard hasRouteContext else { return }
        refresh()
        guard destinationPlace != nil, !isPlanningDirections else { return }
        let reference = lastDirectionsPlanOrigin ?? location.coordinate
        let moved = distance(reference, location.coordinate)
        guard moved >= 25 else { return }
        let now = Date()
        if let last = lastLocationReplanAt, now.timeIntervalSince(last) < 10 { return }
        lastLocationReplanAt = now
        replanDirectionsForLocationMove()
    }

    /// Re-plans active directions from the new foreground position while
    /// keeping the rider's chosen option selected when it still exists.
    private func replanDirectionsForLocationMove() {
        guard let destination = destinationPlace else { return }
        let selectedJourneyID = selectedJourney?.id
        let keepSheet = isShowingDirections
        planDirections(preservingJourneyID: selectedJourneyID)
        if keepSheet, destination.id == destinationPlace?.id {
            isShowingDirections = true
        }
    }

    /// Straight-line distance from the latest foreground fix to the open place
    /// card. Exposed separately so the debug status (and tests) can prove the
    /// walking estimate moves as the user walks.
    var searchedPlaceDistanceMeters: Int? {
        guard let user = userCoordinate, let place = searchedPlace else { return nil }
        let meters = CLLocation(latitude: user.latitude, longitude: user.longitude)
            .distance(from: CLLocation(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude))
        return Int(meters.rounded())
    }

    /// Walking estimate for the place card, kept as a locale-ready value.
    var searchedPlaceWalkText: String? {
        guard let meters = searchedPlaceDistanceMeters else { return nil }
        let minutes = max(1, Int((Double(meters) / 80).rounded(.up)))
        let distanceText = Measurement(value: Double(meters), unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
        return String(localized: "\(distanceText) · about \(minutes) min walk")
    }

    private func updateLocationTimeout() {
        guard locationState == .requesting,
              let requested = locationRequestedAt,
              Date().timeIntervalSince(requested) > 12 else { return }
        // Keep "Finding your location…" while the permission dialog is up.
        guard locationProvider.authorizationStatus != .notDetermined else { return }
        locationState = .unavailable
    }

    // MARK: - Selection

    var selectedRoute: TransitRoute? {
        selectedRouteIndex.flatMap { store.route(at: $0) }
    }

    var selectedDirections: [RouteDirection] {
        selectedRouteIndex.map { store.directions(for: $0) } ?? []
    }

    var selectedDirection: RouteDirection? {
        selectedDirections.first { $0.id == selectedDirectionID }
    }

    var selectedStop: Stop? {
        selectedStopIndex.flatMap { store.stop(at: $0) }
    }

    var trackedDestination: Stop? {
        trackedDestinationIndex.flatMap { store.stop(at: $0) }
    }

    var routeCoordinates: [CLLocationCoordinate2D] {
        selectedDirection?.shape ?? []
    }

    var nextArrivalMinutes: Int? {
        guard let nextArrivalDate else { return nil }
        return max(0, Int(nextArrivalDate.timeIntervalSince(now) / 60))
    }

    var isLive: Bool {
        if case .live = feedStatus { return true }
        return false
    }

    // MARK: - Destination & directions

    /// The place currently pinned on the map: either the searched place or the
    /// destination of an active directions request.
    var pinnedPlace: RoutePlace? {
        destinationPlace ?? searchedPlace
    }

    var activePlaceName: String? {
        pinnedPlace?.name
    }

    var destinationCoordinate: CLLocationCoordinate2D? {
        pinnedPlace?.coordinate
    }

    var destinationName: String? {
        destinationPlace?.name
    }

    var bestTransitJourney: TransitJourney? {
        selectedJourney ?? transitJourneys.first
    }

    var bestRoutePlan: RoutePlan? {
        selectedRoutePlan ?? routePlans.first
    }

    /// Ride mode only makes sense when the focused leg of the itinerary is a
    /// road bus that is actually reporting a live position.
    var canFollowLiveBus: Bool {
        if let journey = selectedJourney {
            guard LiveCapability.supports(journey, store: store),
                  let leg = resolvedFocusedLeg(in: journey),
                  LiveCapability.supports(leg, store: store),
                  let routeIndex = leg.routeIndex else { return false }
            return vehicles.contains { $0.isRealtime && $0.routeIndex == routeIndex }
        }
        return !vehicles.isEmpty
    }

    /// Any planned journey with a ride leg can be followed, even when its
    /// current leg is a scheduled metro, train, tram, funicular or EAV service.
    var canFollowTrip: Bool {
        if let journey = selectedJourney {
            return LiveCapability.supportsTripActivity(journey)
        }
        return !vehicles.isEmpty
    }

    /// Countdown to the alighting stop while following a journey bus.
    var rideProgress: RideProgress? {
        guard isRiding,
              let focusedVehicleID = focusVehicleID,
              let vehicle = vehicles.first(where: { $0.id == focusedVehicleID }),
              let trip = vehicle.trip,
              let sequence = vehicle.currentStopSequence,
              sequence >= 1,
              sequence <= trip.stops.count else { return nil }

        let alightStopIndex: Int?
        if let progress = tripProgress,
           let journey = selectedJourney,
           journey.rideLegs.indices.contains(progress.rideIndex) {
            alightStopIndex = journey.rideLegs[progress.rideIndex].alightingStopIndex
        } else {
            alightStopIndex = selectedJourney?
                .rideLegs.first(where: { $0.id == focusedLegID })?
                .alightingStopIndex ?? trackedDestinationIndex
        }
        guard let alightStopIndex,
              let alightPosition = trip.stops.firstIndex(where: {
                  $0.stopIndex == alightStopIndex
              }),
              alightPosition >= sequence - 1 else { return nil }

        let current = sequence - 1
        let nextIndex = min(current + 1, trip.stops.count - 1)
        let minutes = max(
            0,
            (trip.stops[alightPosition].arrival - trip.stops[current].arrival) / 60
        )
        return RideProgress(
            stopsRemaining: max(0, alightPosition - current),
            nextStopName: store.stop(at: trip.stops[nextIndex].stopIndex)?.name,
            minutesRemaining: minutes
        )
    }

    /// Stops between the followed vehicle and the selected waiting stop, used
    /// when a line is tracked without a full journey.
    var focusedStopsAway: Int? {
        guard let focusVehicleID,
              let vehicle = vehicles.first(where: { $0.id == focusVehicleID }),
              let trip = vehicle.trip,
              let sequence = vehicle.currentStopSequence,
              sequence >= 1,
              let stopIndex = selectedStopIndex,
              let position = trip.stops.firstIndex(where: { $0.stopIndex == stopIndex }) else {
            return nil
        }
        return max(0, position - (sequence - 1))
    }

    func openSearch() {
        isShowingPicker = false
        isShowingDirections = false
        searchModel.open()
    }

    /// Pins a search result on the map. No directions are calculated yet: the
    /// place card offers a single "Directions" button, like a normal map app.
    func selectPlace(_ place: RoutePlace) {
        searchModel.close()
        isShowingDirections = false
        searchedPlace = place
        destinationPlace = nil
        resetDirectionResults()
        clearSelection()
        mapFocusToken += 1
    }

    func startDirections() {
        guard let place = searchedPlace ?? destinationPlace else {
            openSearch()
            return
        }
        searchedPlace = place
        destinationPlace = place
        resetDirectionResults()
        searchModel.close()
        isShowingDirections = true
        planDirections()
    }

    func openDirections() {
        guard destinationPlace != nil else {
            if searchedPlace != nil {
                startDirections()
            } else {
                openSearch()
            }
            return
        }

        searchModel.close()
        isShowingPicker = false
        isShowingDirections = true

        // Transit options are timetable-bound; refresh them when the sheet is
        // reopened after a while instead of showing an old departure.
        if directionsMode == .transit,
           let generated = transitPlanGeneratedAt,
           now.timeIntervalSince(generated) > 120 {
            // Re-price the timetable but keep the rider's chosen option.
            planDirections(preservingJourneyID: selectedJourney?.id)
        }
    }

    func closeDirections() {
        isShowingDirections = false
    }

    func setDestination(_ place: RoutePlace) {
        searchedPlace = place
        startDirections()
    }

    /// Leaves the directions sheet and brings the search field back up. The
    /// current destination stays on the map until a new place is chosen, so
    /// cancelling the search does not lose the route.
    func changeDestination() {
        isShowingDirections = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            self.openSearch()
        }
    }

    func clearDestination() {
        searchedPlace = nil
        destinationPlace = nil
        resetDirectionResults()
        _ = requestGate.begin()
        isShowingDirections = false
        clearSelection()
    }

    // MARK: - Saved places

    /// Drops a pin from a map long-press and asks for an optional name.
    func dropPin(at coordinate: CLLocationCoordinate2D) {
        Task { @MainActor in
            let place = await Self.placeForDroppedPin(at: coordinate)
            selectPlace(place)
            savedPlacesModel.beginNaming(place)
        }
    }

    private static func placeForDroppedPin(at coordinate: CLLocationCoordinate2D) async -> RoutePlace {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        var name = "Dropped pin"
        var subtitle: String? = String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)
        if let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            let street = [placemark.thoroughfare, placemark.subThoroughfare]
                .compactMap { $0 }
                .joined(separator: " ")
            if let candidate = placemark.name?.trimmingCharacters(in: .whitespacesAndNewlines),
               !candidate.isEmpty {
                name = candidate
            } else if !street.isEmpty {
                name = street
            }
            if !street.isEmpty {
                subtitle = street
            }
        }
        return RoutePlace.mapItem(
            name: name,
            subtitle: subtitle,
            coordinate: coordinate,
            nearestStopIndex: nil
        )
    }

    /// Routes to a saved place through the normal destination flow, so saved
    /// stops also use their stable GTFS id after a feed refresh.
    func route(to savedPlace: SavedPlace) {
        savedPlacesModel.close()
        let place = savedPlace.routePlace(in: store)
        setDestination(place)
        mapFocusToken += 1
    }

    func openSavedPlaces() {
        isShowingPicker = false
        searchModel.close()
        savedPlacesModel.open()
    }

    @discardableResult
    func handleDeepLink(_ url: URL) -> Bool {
        if TripActivityLink.isTrip(url) {
            return openFollowedTrip()
        }
        guard let id = SavedPlaceLink.savedPlaceID(from: url) else { return false }
        guard let saved = savedPlacesModel.places.first(where: { $0.id == id }) else {
            // Keep the link useful after a place was deleted: show the list
            // instead of silently doing nothing.
            openSavedPlaces()
            return true
        }
        route(to: saved)
        return true
    }

    /// Opens the map on the current leg after a tap on the Live Activity or a
    /// trip widget. The activity only exists while the app knows the journey,
    /// so a cold launch without state returns false rather than inventing one.
    @discardableResult
    private func openFollowedTrip() -> Bool {
        guard let journey = selectedJourney else { return false }
        searchModel.close()
        isShowingPicker = false
        savedPlacesModel.close()
        isShowingDirections = false

        if let progress = tripProgress,
           journey.rideLegs.indices.contains(progress.rideIndex) {
            let leg = journey.rideLegs[progress.rideIndex]
            focusedLegID = leg.id
            applyFocusRouteFields(to: leg)
        }
        refresh()
        mapFocusToken += 1
        return true
    }

    private func resetDirectionResults() {
        if isRiding, selectedJourney != nil {
            endTrip()
        }
        selectedJourney = nil
        selectedRoutePlan = nil
        focusedLegID = nil
        transitJourneys = []
        scheduledTransitJourneys = []
        routePlans = []
        directionsOverlay = nil
        directionsError = nil
        isPlanningDirections = false
        transitPlanGeneratedAt = nil
        journeyRouteIndex = nil
        tripProgress = nil
        tripNavigator = nil
        navigationInstruction = nil
        manualFocusedLegID = nil
        lastAutomaticProgressKey = nil
        cancelWalkingRefinement(clearCache: true)
    }

    /// Invalidates an in-flight MapKit walking lookup so a late response can
    /// never overwrite a newer journey's overlay.
    private func cancelWalkingRefinement(clearCache: Bool) {
        walkingRefinementToken = UUID()
        isLoadingWalkingRoutes = false
        unavailableWalkingLegIDs = []
        resolvedWalkingRoutes = [:]
        if clearCache {
            walkingRouteCache = [:]
        }
    }

    func setDirectionsMode(_ mode: TravelMode) {
        guard mode != directionsMode else { return }
        directionsMode = mode
        planDirections()
    }

    func planDirections(preservingJourneyID: String? = nil) {
        guard let destination = destinationPlace else { return }

        directionsTask?.cancel()
        let requestID = requestGate.begin()
        directionsError = nil
        isPlanningDirections = true
        let origin = userCoordinate ?? JourneyPlanner.naplesCenter
        lastDirectionsPlanOrigin = origin
        let mode = directionsMode

        switch mode {
        case .transit:
            directionsTask = Task { @MainActor in
                // Let the loading state reach the screen before the planner
                // walks the timetable.
                await Task.yield()
                guard self.requestGate.isCurrent(requestID),
                      self.destinationPlace?.id == destination.id else { return }

                let started = Date()
                let store = self.store
                let decisions = self.decisions
                let savedPlaces = self.savedPlaces
                let scorer = self.scorer
                let planNow = self.now
                // The timetable walk is CPU-bound and touches no UI state, so
                // keep it off the main actor. The store's lookup tables are
                // immutable after loading and therefore safe to share.
                let journeys = await TransitJourneyPlanner.planConcurrently(
                    store: store,
                    origin: origin,
                    destination: destination,
                    now: planNow,
                    decisions: decisions,
                    savedPlaces: savedPlaces,
                    scorer: scorer
                )
                guard !Task.isCancelled else { return }
                if ProcessInfo.processInfo.environment["DEBUG_PLAN"] == "1" {
                    let preview = journeys.prefix(6).map {
                        "\($0.rideLegs.first?.routeShortName ?? "?") \($0.totalMinutes)m"
                    }.joined(separator: ", ")
                    AppLog.planner.debug(
                        "GUI plan: \(journeys.count, privacy: .public) journeys in \(Date().timeIntervalSince(started) * 1000, privacy: .public) ms; \(preview, privacy: .private)"
                    )
                }
                guard self.requestGate.isCurrent(requestID) else { return }

                self.scheduledTransitJourneys = journeys
                self.transitPlanGeneratedAt = self.now
                // Start empty so the first rerank installs the suggestion
                // order (top suggestion first, all other options after it).
                self.transitJourneys = []
                self.routePlans = []
                self.selectedRoutePlan = nil
                self.personalisation.prepareForNewList()
                self.rerankTransitJourneys()
                self.isPlanningDirections = false

                let preferred = self.pendingDemoJourneyRoute.flatMap { name in
                    self.transitJourneys.first { journey in
                        journey.rideLegs.contains {
                            $0.routeShortName?.caseInsensitiveCompare(name) == .orderedSame
                        }
                    }
                }
                self.pendingDemoJourneyRoute = nil
                // A location-driven re-plan keeps the rider's chosen option
                // selected instead of jumping back to the first row.
                let preserved = preservingJourneyID.flatMap { id in
                    self.transitJourneys.first { $0.id == id }
                }

                if let chosen = preserved ?? preferred ?? self.transitJourneys.first {
                    self.previewJourney(chosen)
                } else {
                    self.selectedJourney = nil
                    self.directionsOverlay = nil
                    self.directionsError = "No sensible public transport trip in the next hour. Try car, walk or bike."
                }
            }

        case .car, .walking, .cycling:
            transitJourneys = []
            selectedJourney = nil
            directionsOverlay = nil

            directionsTask = Task { @MainActor in
                do {
                    let plan = try await MapKitRouteProvider.plan(
                        from: origin,
                        to: destination.coordinate,
                        mode: mode
                    )
                    guard self.requestGate.isCurrent(requestID),
                          self.destinationPlace?.id == destination.id,
                          self.directionsMode == mode else { return }
                    self.routePlans = [plan]
                    self.isPlanningDirections = false
                    self.selectRoutePlan(plan, closeSheet: false)
                } catch {
                    guard self.requestGate.isCurrent(requestID) else { return }
                    self.routePlans = []
                    self.selectedRoutePlan = nil
                    self.directionsOverlay = nil
                    self.isPlanningDirections = false
                    self.directionsError = error.localizedDescription
                }
            }
        }
    }

    /// Draws a journey on the map without closing the directions sheet.
    /// Every preview — including the default option after planning and any
    /// re-ranked option — resolves its own real MapKit walking geometry and
    /// starts focused on its first ride leg.
    func previewJourney(_ journey: TransitJourney) {
        let journeyChanged = selectedJourney?.id != journey.id
        if isRiding, journeyChanged {
            // A journey change cancels every reminder and the Live Activity
            // for the old itinerary before the new leg set is scheduled.
            cancelLeaveNotification()
            trip.endLiveActivity()
        }
        selectedJourney = journey
        selectedRoutePlan = nil
        routePlans = []
        manualFocusedLegID = nil
        focusedLegID = journey.rideLegs.first?.id
        resolvedWalkingRoutes = [:]
        unavailableWalkingLegIDs = []
        isLoadingWalkingRoutes = false
        // A newly chosen option restarts navigation at its first leg.
        if isRiding {
            tripProgress = nil
            tripNavigator = nil
            navigationInstruction = nil
            lastAutomaticProgressKey = nil
        }
        // Until MapKit returns, draw only the ride segments. The planner's
        // straight-line walk estimates never reach the map.
        directionsOverlay = buildDirectionsOverlay(for: journey)
        applyFocusRouteFields(to: journey.rideLegs.first)

        refresh()
        if isRiding, journeyChanged {
            scheduleLeaveNotificationIfNeeded()
        }
        mapFocusToken += 1
        refineWalkingRoutes(for: journey)
    }

    /// How the selected journey's walk leg should be presented right now.
    enum WalkingLegDisplayState: Equatable {
        case idle
        case loading
        case real
        case approximate
        case unavailable
    }

    func walkingLegState(_ leg: TransitJourneyLeg) -> WalkingLegDisplayState {
        guard leg.kind == .walk else { return .idle }
        if let route = resolvedWalkingRoutes[leg.id] {
            guard route.isDrawable else { return .unavailable }
            return route.isApproximate ? .approximate : .real
        }
        if isLoadingWalkingRoutes, legNeedsWalkingRoute(leg) {
            return .loading
        }
        return .idle
    }

    private func legNeedsWalkingRoute(_ leg: TransitJourneyLeg) -> Bool {
        guard leg.kind == .walk,
              let first = leg.coordinates.first,
              let last = leg.coordinates.last else { return false }
        return distance(first, last) >= 20
    }

    func selectJourney(_ journey: TransitJourney) {
        // Tapping the already-selected option keeps it open and highlighted.
        guard selectedJourney?.id != journey.id else { return }
        previewJourney(journey)
        logDecisionIfNeeded(for: journey, source: .selected)
        // Keep the directions sheet open and every other option visible: the
        // selected option expands into a step-by-step itinerary, exactly like a
        // normal map app. "Show on map" is available when the rider wants the
        // full map.
    }

    // MARK: - Personalisation settings

    var personalisationEnabled: Bool { observePersonalisation(); return personalisation.isEnabled }
    var personalisationDecisionCount: Int { observePersonalisation(); return personalisation.decisionCount }
    var personalisationTrainingCount: Int { observePersonalisation(); return personalisation.trainingCount }
    var isLearningPreferences: Bool { observePersonalisation(); return personalisation.isLearning }

    /// `DecisionLog` is a plain model, so a change to its contents is not
    /// observable on its own. Reading the service revision inside each getter
    /// makes Observation invalidate the views that show those counts.
    private func observePersonalisation() {
        _ = personalisation.revision
    }

    func openSettings() { isShowingSettings = true }

    func setPersonalisationEnabled(_ enabled: Bool) {
        personalisation.setEnabled(enabled)
        rerankTransitJourneys()
    }

    func setTripRemindersEnabled(_ enabled: Bool) {
        guard tripRemindersEnabled != enabled else { return }
        trip.setRemindersEnabled(enabled)
        if enabled, isRiding {
            requestNotificationPermissionIfNeeded()
            scheduleLeaveNotificationIfNeeded()
        } else if !enabled {
            cancelLeaveNotification()
        }
    }

    func resetPersonalisationLearning() {
        personalisation.resetLearning()
        rerankTransitJourneys()
    }

    func deletePersonalisationHistory() {
        personalisation.deleteHistory()
        searchModel.clearRecents()
        rerankTransitJourneys()
    }

    private func logDecisionIfNeeded(
        for journey: TransitJourney,
        source: DecisionSource
    ) {
        guard directionsMode == .transit,
              let destination = destinationPlace else { return }
        personalisation.record(
            journey: journey,
            source: source,
            shownJourneys: transitJourneys,
            now: now,
            origin: userCoordinate,
            destination: destination,
            context: journeyContext(for: destination, at: now),
            store: store
        )
    }

    func selectRoutePlan(_ plan: RoutePlan, closeSheet: Bool = true) {
        selectedRoutePlan = plan
        selectedJourney = nil
        focusedLegID = nil
        transitJourneys = []

        selectedRouteIndex = nil
        selectedDirectionID = nil
        selectedStopIndex = nil
        trackedDestinationIndex = nil
        vehicles = []
        nextArrivalDate = nil
        feedStatus = .none
        journeyRouteIndex = nil

        directionsOverlay = DirectionsOverlay(
            id: "plan-\(plan.id)",
            segments: [
                DirectionsOverlay.Segment(
                    id: plan.id,
                    coordinates: plan.coordinates,
                    style: overlayStyle(for: plan.mode)
                )
            ]
        )
        if closeSheet { isShowingDirections = false }
        mapFocusToken += 1
    }

    /// Highlights a particular ride leg of the selected journey (useful when a
    /// trip uses two lines). Manual focus is preserved across ticks until the
    /// next automatic `TripProgress` phase or leg change wins again.
    func focusLeg(_ leg: TransitJourneyLeg) {
        guard leg.kind == .ride,
              let journey = selectedJourney,
              journey.rideLegs.contains(where: { $0.id == leg.id }) else { return }
        manualFocusedLegID = leg.id
        applyFocus(to: leg, moveCamera: true, refreshNow: true)
    }

    /// The ride leg the map, highlighted line, live ETA and stops-away follow.
    var focusedLeg: TransitJourneyLeg? {
        guard let journey = selectedJourney else { return nil }
        return resolvedFocusedLeg(in: journey)
    }

    private func resolvedFocusedLeg(in journey: TransitJourney) -> TransitJourneyLeg? {
        if let focusedLegID,
           let leg = journey.rideLegs.first(where: { $0.id == focusedLegID }) {
            return leg
        }
        return journey.rideLegs.first
    }

    /// Copies a ride leg's route/stop fields into the selection state used by
    /// vehicle rebuilding, highlighted line colour, ETA, stops-away and camera.
    private func applyFocusRouteFields(to leg: TransitJourneyLeg?) {
        guard let leg,
              let routeIndex = leg.routeIndex,
              let direction = leg.direction else { return }
        selectedRouteIndex = routeIndex
        selectedDirectionID = "\(routeIndex)-\(direction)"
        selectedStopIndex = leg.boardingStopIndex
        trackedDestinationIndex = leg.alightingStopIndex
        journeyRouteIndex = routeIndex
        realtime.resetAttempt()
    }

    private func applyFocus(
        to leg: TransitJourneyLeg,
        moveCamera: Bool,
        refreshNow: Bool
    ) {
        focusedLegID = leg.id
        applyFocusRouteFields(to: leg)
        if refreshNow { refresh() }
        if let journey = selectedJourney, directionsOverlay != nil {
            directionsOverlay = buildDirectionsOverlay(for: journey)
        }
        if moveCamera { mapFocusToken += 1 }
    }

    // MARK: - Current-leg progress

    var tripHasArrived: Bool {
        tripNavigator?.hasArrived == true || tripProgress?.phase == .arrived
    }

    var missedBusOffer: MissedBusOffer? {
        tripNavigator?.missedBus
    }

    private func tripDestinationName(for journey: TransitJourney) -> String {
        destinationPlace?.name
            ?? journey.rideLegs.last?
                .alightingStopIndex
                .flatMap { store.stop(at: $0)?.name }
            ?? "your destination"
    }

    /// Advances the pure `TripNavigator` for the followed journey from real
    /// location and the followed vehicle, then pushes automatic phase/leg
    /// changes into the focus fields. A manual tap survives while the progress
    /// key is unchanged; the next automatic change clears it.
    private func advanceTripProgress(at current: Date) {
        guard isRiding, let journey = selectedJourney else {
            if tripProgress != nil { tripProgress = nil }
            if tripNavigator != nil { tripNavigator = nil }
            if navigationInstruction != nil { navigationInstruction = nil }
            return
        }

        var etas: [String: LiveBusArrival] = [:]
        for leg in journey.rideLegs {
            if let live = liveArrival(
                for: leg,
                notBefore: earliestCatch(for: leg, in: journey),
                walkMinutesBefore: walkMinutesBefore(leg, in: journey)
            ) {
                etas[leg.id] = live
            }
        }

        let previousState = tripNavigator
        guard let result = TripNavigator.advance(
            previous: previousState,
            journey: journey,
            store: store,
            now: current,
            location: userCoordinate,
            liveETA: etas,
            vehicle: navigationVehicleSnapshot(for: journey, state: previousState, liveETA: etas),
            walkingRoutes: resolvedWalkingRoutes,
            destinationName: tripDestinationName(for: journey)
        ) else { return }

        let state = result.state
        tripNavigator = state
        tripProgress = result.progressSnapshot
        navigationInstruction = result.instruction

        guard journey.rideLegs.indices.contains(state.rideIndex) else { return }
        let leg = journey.rideLegs[state.rideIndex]
        let automaticKey = "\(state.rideIndex)-\(state.phase.rawValue)"
        let automaticChanged = lastAutomaticProgressKey != automaticKey
        if automaticChanged {
            // Automatic phase/leg changes beat manual tap focus.
            lastAutomaticProgressKey = automaticKey
            manualFocusedLegID = nil
            focusedLegID = leg.id
            if previousState?.rideIndex != state.rideIndex {
                // A followed vehicle from the previous leg is no longer the
                // rider's bus; do not let its disappearance stop the trip.
                focusVehicleID = nil
                lastFocusVehicle = nil
                focusMissingSince = nil
            }
            applyFocusRouteFields(to: leg)
            if directionsOverlay != nil {
                directionsOverlay = buildDirectionsOverlay(for: journey)
            }
            mapFocusToken += 1
            // The set of upcoming legs changed: replace the per-leg reminders.
            scheduleLeaveNotificationIfNeeded()
        } else if manualFocusedLegID == nil, focusedLegID != leg.id {
            // e.g. journey was replaced/refined with the same progress key.
            applyFocus(to: leg, moveCamera: true, refreshNow: false)
        }

        handleNavigationEvents(result.events, journey: journey, state: state)
        if !result.events.isEmpty, !automaticChanged {
            scheduleLeaveNotificationIfNeeded()
        }
        if state.isOffRoute,
           state.phase == .walkingToStop || state.phase == .transferWalk || state.phase == .finalWalk {
            rerouteWalkingIfNeeded(for: journey)
        }
    }

    /// The current ride leg's real vehicle, never a vehicle from another line
    /// and never a timetable animation pretending to be live.
    private func navigationVehicleSnapshot(
        for journey: TransitJourney,
        state: TripNavigator?,
        liveETA: [String: LiveBusArrival]
    ) -> TripVehicleSnapshot? {
        let rideIndex = min(max(state?.rideIndex ?? 0, 0), max(journey.rideLegs.count - 1, 0))
        guard journey.rideLegs.indices.contains(rideIndex) else { return nil }
        let ride = journey.rideLegs[rideIndex]
        var candidates = vehicles.filter {
            $0.isRealtime && $0.routeIndex == ride.routeIndex && ($0.direction == ride.direction)
        }
        if let last = lastFocusVehicle,
           last.isRealtime,
           last.routeIndex == ride.routeIndex,
           last.direction == ride.direction,
           !candidates.contains(where: { $0.id == last.id }) {
            candidates.append(last)
        }
        let live = liveETA[ride.id] ?? liveArrival(
            for: ride,
            notBefore: earliestCatch(for: ride, in: journey),
            walkMinutesBefore: walkMinutesBefore(ride, in: journey)
        )
        let match = candidates.first(where: { $0.id == focusVehicleID })
            ?? live.flatMap { arrival in
                candidates.first(where: {
                    $0.id == arrival.id
                        || $0.id == "live-\(arrival.vehicleID)"
                        || $0.id == arrival.vehicleID
                })
            }
            ?? (state?.phase == .onBoard && lastFocusVehicle?.routeIndex == ride.routeIndex
                ? lastFocusVehicle
                : nil)
        guard let match else { return nil }
        return TripVehicleSnapshot(
            id: match.id,
            coordinate: match.coordinate,
            trip: match.trip,
            currentStopSequence: match.currentStopSequence,
            isRealtime: match.isRealtime
        )
    }

    private func handleNavigationEvents(
        _ events: [TripNavigationEvent],
        journey: TransitJourney,
        state: TripNavigator
    ) {
        guard !events.isEmpty else { return }
        for event in events {
            TripHaptics.play(event)
        }
    }

    /// Off-route while walking triggers one automatic re-route from the
    /// rider's current position to the same walking leg's destination.
    private func rerouteWalkingIfNeeded(for journey: TransitJourney) {
        guard isRiding,
              let state = tripNavigator,
              state.isOffRoute,
              let leg = TripNavigator.currentWalkingLeg(for: state, in: journey),
              let from = userCoordinate,
              let to = leg.coordinates.last,
              distance(from, to) >= 20 else { return }
        let now = Date()
        if let last = lastWalkingRerouteAt, now.timeIntervalSince(last) < 15 { return }
        lastWalkingRerouteAt = now
        let journeyID = journey.id
        let legID = leg.id
        walkingRerouteTask?.cancel()
        walkingRerouteTask = Task { @MainActor [weak self] in
            let route = await WalkingRouter.shared.route(from: from, to: to)
            guard !Task.isCancelled else { return }
            self?.applyWalkingReroute(route, journeyID: journeyID, legID: legID)
        }
    }

    private func applyWalkingReroute(_ route: WalkingRoute, journeyID: String, legID: String) {
        guard isRiding,
              let current = selectedJourney,
              current.id == journeyID,
              !route.isApproximate,
              route.isDrawable,
              route.coordinates.count >= 2,
              route.minutes > 0 else { return }

        resolvedWalkingRoutes[legID] = route
        var cache = walkingRouteCache[journeyID] ?? [:]
        cache[legID] = route
        walkingRouteCache[journeyID] = cache

        let updated = current.updatingWalking(using: [legID: route])
        selectedJourney = updated
        if let index = transitJourneys.firstIndex(where: { $0.id == updated.id }) {
            transitJourneys[index] = updated
        }
        if let index = scheduledTransitJourneys.firstIndex(where: { $0.id == updated.id }) {
            scheduledTransitJourneys[index] = scheduledTransitJourneys[index]
                .updatingWalking(using: [legID: route])
        }
        if var state = tripNavigator {
            state.isOffRoute = false
            state.distanceFromWalkRoute = nil
            state.walkProgressMeters = 0
            state.walkStepIndex = 0
            state.distanceToNextTurn = nil
            tripNavigator = state
        }
        if directionsOverlay != nil {
            directionsOverlay = buildDirectionsOverlay(for: updated)
        }
        rerankAfterWalkingRefinement()
        refresh()
        scheduleLeaveNotificationIfNeeded()
    }

    /// Builds the overlay for a journey using only resolved walking routes, with
    /// the focused leg highlighted and a fresh revision so the map redraws.
    private func buildDirectionsOverlay(for journey: TransitJourney) -> DirectionsOverlay {
        overlayRevision += 1
        return JourneyOverlayBuilder.makeOverlay(
            for: journey,
            walkingRoutes: resolvedWalkingRoutes,
            store: store,
            focusedLegID: focusedLegID,
            revision: overlayRevision
        )
    }

    private func isShowingOverlay(for journey: TransitJourney) -> Bool {
        directionsOverlay?.id.hasPrefix(
            JourneyOverlayBuilder.overlayPrefix(journeyID: journey.id)
        ) == true
    }

    // MARK: - Live bus arrival at a journey leg

    func liveArrival(
        for leg: TransitJourneyLeg?,
        notBefore: Date? = nil,
        walkMinutesBefore: Int = 0
    ) -> LiveBusArrival? {
        liveArrival(
            for: leg,
            notBefore: notBefore,
            walkMinutesBefore: walkMinutesBefore,
            from: realtime.snapshot,
            reference: Date()
        )
    }

    private func liveArrival(
        for leg: TransitJourneyLeg?,
        notBefore: Date?,
        walkMinutesBefore: Int,
        from snapshot: ANMRealtimeSnapshot?,
        reference: Date
    ) -> LiveBusArrival? {
        LiveArrivalCalculator.arrival(
            for: leg,
            notBefore: notBefore,
            walkMinutesBefore: walkMinutesBefore,
            snapshot: snapshot,
            reference: reference,
            defaultLowerBound: now,
            store: store
        )
    }

    /// The live bus the rider can actually catch after walking to the stop.
    /// Journeys whose only rides are rail/metro/funicular have no live bus.
    /// Tries every road leg, so a live second bus is still reported when the
    /// first bus has no vehicle in the feed.
    func liveArrival(forJourney journey: TransitJourney) -> LiveBusArrival? {
        // ETA and stops-away belong to the focused/current leg only. If the
        // current leg is metro or rail there is no live bus ETA to borrow from
        // a later leg; once the trip auto-advances to a bus leg its ETA shows.
        guard let leg = resolvedFocusedLeg(in: journey) else { return nil }
        return liveArrival(
            for: leg,
            notBefore: earliestCatch(for: leg, in: journey),
            walkMinutesBefore: walkMinutesBefore(leg, in: journey)
        )
    }

    /// Walking minutes between leaving home and reaching this leg's stop.
    private func walkMinutesBefore(_ leg: TransitJourneyLeg, in journey: TransitJourney) -> Int {
        guard let index = journey.legs.firstIndex(where: { $0.id == leg.id }) else { return 0 }
        return journey.legs[..<index]
            .filter { $0.kind == .walk }
            .reduce(0) { $0 + $1.minutes }
    }

    /// The road leg the map should follow: the tapped leg first, then the
    /// first one with live data, otherwise the first road leg.
    func liveBusRide(for journey: TransitJourney) -> TransitJourneyLeg? {
        for leg in orderedRoadLegs(in: journey) {
            if liveArrival(for: leg, notBefore: earliestCatch(for: leg, in: journey)) != nil {
                return leg
            }
        }
        return orderedRoadLegs(in: journey).first
    }

    /// Road legs of a journey, with the tapped leg promoted to the front.
    private func orderedRoadLegs(in journey: TransitJourney) -> [TransitJourneyLeg] {
        var legs = journey.rideLegs.filter { LiveCapability.supports($0, store: store) }
        if let focusedLegID,
           let index = legs.firstIndex(where: { $0.id == focusedLegID }) {
            legs.insert(legs.remove(at: index), at: 0)
        }
        return legs
    }

    /// A bus can only be caught after the preceding walk/ride and close to its
    /// scheduled departure. Using only the timetable time would advertise a bus
    /// that leaves before the rider reaches the stop.
    private func earliestCatch(for leg: TransitJourneyLeg, in journey: TransitJourney) -> Date {
        let walkReady = now.addingTimeInterval(
            TimeInterval(priorMinutes(to: leg, in: journey) * 60)
        )
        guard let scheduled = leg.departure else { return walkReady }
        return max(walkReady, scheduled.addingTimeInterval(-600))
    }

    private func priorMinutes(to leg: TransitJourneyLeg, in journey: TransitJourney) -> Int {
        guard let index = journey.legs.firstIndex(where: { $0.id == leg.id }) else { return 0 }
        return journey.legs[..<index].reduce(0) { $0 + $1.minutes }
    }

    /// The one context shared by ranking and decision logging. It only stores
    /// coarse cells; the exact coordinate is used transiently to measure
    /// walking access and then discarded.
    private func journeyContext(for destination: RoutePlace, at date: Date) -> JourneyContext {
        let origin = userCoordinate ?? JourneyPlanner.naplesCenter
        return JourneyContext.make(
            now: date,
            origin: origin,
            destination: destination.coordinate,
            originCell: userCoordinate.map(JourneyCell.init) ?? .unknown,
            destinationCell: JourneyCell(coordinate: destination.coordinate),
            store: store,
            savedPlaces: savedPlaces,
            decisions: decisions
        )
    }

    /// Re-prices scheduled journeys with live bus ETAs and re-ranks them.
    /// Existing rows keep their place and identity so a 15-second poll, a
    /// walking refinement or a training completion can never make a tapped
    /// option jump away or vanish. Only the top suggestion may move, and only
    /// when the caller explicitly requests it.
    func rerankTransitJourneys(moveSuggestionToTop: Bool = false) {
        guard let destination = destinationPlace,
              directionsMode == .transit else { return }

        let adjusted = scheduledTransitJourneys.map { scheduled -> TransitJourney in
            // Re-apply any real walking durations already resolved for this
            // journey so a live re-rank never reverts it to planner estimates.
            let journey = scheduled.updatingWalking(using: walkingRouteCache[scheduled.id] ?? [:])
            // A live delay can only re-price a single-ride bus journey. On a
            // multi-leg trip the later departures are fixed timetable times, so
            // shifting every leg would invent buses that never run. Those
            // journeys keep their scheduled times and still show the live ETA.
            guard journey.rideLegs.count == 1,
                  let ride = journey.rideLegs.first,
                  LiveCapability.supports(ride, store: store),
                  let scheduledDeparture = ride.departure else { return journey }
            let walkMinutes = journey.legs.first?.minutes ?? 0
            let walkReady = now.addingTimeInterval(TimeInterval(walkMinutes * 60))
            let earliest = max(walkReady, scheduledDeparture.addingTimeInterval(-600))
            guard let live = liveArrival(for: ride, notBefore: earliest) else { return journey }
            let shift = live.expected.timeIntervalSince(scheduledDeparture)
            guard abs(shift) > 30 else { return journey }
            return journey.shifted(by: shift)
        }

        let context = journeyContext(for: destination, at: now)
        let ranked = TransitJourneyPlanner.rank(
            adjusted,
            store: store,
            context: context,
            decisions: decisions,
            scorer: scorer
        )
        applyRerankedOptions(ranked, moveSuggestionToTop: moveSuggestionToTop)
    }

    /// Installs a new ranking without dropping options. By default existing
    /// rows keep their order (and the chosen row stays exactly where it was);
    /// the selected copy is refreshed by journey id.
    private func applyRerankedOptions(_ ranked: [TransitJourney], moveSuggestionToTop: Bool) {
        let merged = RouteOptionOrder.merge(
            previous: transitJourneys,
            reranked: ranked,
            moveSuggestionToTop: moveSuggestionToTop
        )
        transitJourneys = merged
        if let selected = selectedJourney,
           let updated = merged.first(where: { $0.id == selected.id }) {
            selectedJourney = updated
        }
    }

    func liveArrivals(
        routeIndex: Int,
        direction: Int,
        boardingStopIndex: Int
    ) -> [LiveBusArrival] {
        LiveArrivalCalculator.arrivals(
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            snapshot: realtime.snapshot,
            reference: Date(),
            store: store
        )
    }

    /// Resolves real MapKit geometry for every access, transfer and egress
    /// walk leg of a journey. Called for the default option after planning and
    /// for every option the rider previews or that re-ranking selects.
    private func refineWalkingRoutes(for journey: TransitJourney) {
        let walkLegs = journey.legs.filter { legNeedsWalkingRoute($0) }
        let token = UUID()
        walkingRefinementToken = token

        guard !walkLegs.isEmpty else {
            isLoadingWalkingRoutes = false
            unavailableWalkingLegIDs = []
            let cached = walkingRouteCache[journey.id] ?? [:]
            resolvedWalkingRoutes = cached
            if isShowingOverlay(for: journey) {
                directionsOverlay = buildDirectionsOverlay(for: journey)
            }
            return
        }

        let cached = walkingRouteCache[journey.id] ?? [:]
        isLoadingWalkingRoutes = true
        resolvedWalkingRoutes = [:]

        if walkLegs.allSatisfy({ cached[$0.id] != nil }) {
            completeWalkingRefinement(for: journey, routes: cached, token: token)
            return
        }

        Task { [weak self] in
            let routes = await Self.resolveWalkingRoutes(for: walkLegs, cached: cached)
            self?.completeWalkingRefinement(for: journey, routes: routes, token: token)
        }
    }

    private nonisolated static func resolveWalkingRoutes(
        for walkLegs: [TransitJourneyLeg],
        cached: [String: WalkingRoute]
    ) async -> [String: WalkingRoute] {
        await withTaskGroup(
            of: (String, WalkingRoute).self,
            returning: [String: WalkingRoute].self
        ) { group in
            for leg in walkLegs {
                guard let start = leg.coordinates.first,
                      let end = leg.coordinates.last else { continue }
                if let route = cached[leg.id] {
                    group.addTask { (leg.id, route) }
                } else {
                    group.addTask {
                        let route = await WalkingRouter.shared.route(from: start, to: end)
                        return (leg.id, route)
                    }
                }
            }
            var results: [String: WalkingRoute] = [:]
            for await (id, route) in group {
                results[id] = route
            }
            return results
        }
    }

    private func completeWalkingRefinement(
        for journey: TransitJourney,
        routes: [String: WalkingRoute],
        token: UUID
    ) {
        guard walkingRefinementToken == token,
              let current = selectedJourney,
              current.id == journey.id else { return }

        walkingRouteCache[journey.id] = routes
        resolvedWalkingRoutes = routes
        unavailableWalkingLegIDs = Set(
            journey.legs
                .filter { legNeedsWalkingRoute($0) && !(routes[$0.id]?.isDrawable ?? false) }
                .map(\.id)
        )
        isLoadingWalkingRoutes = false

        // Real walk durations can change the totals and the ranking. Every
        // presentation (list, detail, Live Activity) reads this refined copy.
        let refined = current.updatingWalking(using: routes)
        selectedJourney = refined
        if let index = transitJourneys.firstIndex(where: { $0.id == refined.id }) {
            transitJourneys[index] = refined
        }
        if let index = scheduledTransitJourneys.firstIndex(where: { $0.id == refined.id }) {
            // Keep the unshifted timetable base as the source of truth for
            // later live re-pricing; only its walking durations change here.
            let base = scheduledTransitJourneys[index]
            scheduledTransitJourneys[index] = base.updatingWalking(using: routes)
        }
        if isShowingOverlay(for: refined) {
            directionsOverlay = buildDirectionsOverlay(for: refined)
        }
        rerankAfterWalkingRefinement()
    }

    /// Re-scores the visible offers after MapKit walking times replace the
    /// 80 m/min estimates. Live re-pricing rebuilds from the scheduled base
    /// later, so this only changes the current list.
    private func rerankAfterWalkingRefinement() {
        guard directionsMode == .transit,
              let destination = destinationPlace,
              !transitJourneys.isEmpty else { return }
        let now = Date()
        let ranked = TransitJourneyPlanner.rank(
            transitJourneys,
            store: store,
            context: journeyContext(for: destination, at: now),
            decisions: decisions,
            scorer: scorer
        )
        // Walking refinements update prices in place; the chosen row keeps
        // its position and stays highlighted while its itinerary changes.
        applyRerankedOptions(ranked, moveSuggestionToTop: false)
    }

    private func overlayStyle(for mode: TravelMode) -> OverlayStyle {
        switch mode {
        case .car: return .car
        case .cycling: return .cycling
        case .walking, .transit: return .walking(approximate: false)
        }
    }

    func applySelection(
        routeIndex: Int,
        directionID: String,
        stopIndex: Int,
        destinationStopIndex: Int? = nil
    ) {
        searchedPlace = nil
        destinationPlace = nil
        searchModel.close()
        isShowingDirections = false
        transitJourneys = []
        scheduledTransitJourneys = []
        routePlans = []
        selectedJourney = nil
        selectedRoutePlan = nil
        focusedLegID = nil
        directionsOverlay = nil
        directionsError = nil
        journeyRouteIndex = nil
        cancelWalkingRefinement(clearCache: true)

        selectedRouteIndex = routeIndex
        selectedDirectionID = directionID
        selectedStopIndex = stopIndex
        trackedDestinationIndex = destinationStopIndex
        resetRideState()
        isShowingPicker = false
        realtime.resetAttempt()
        refresh()
    }

    func clearSelection() {
        selectedRouteIndex = nil
        selectedDirectionID = nil
        selectedStopIndex = nil
        trackedDestinationIndex = nil
        focusedLegID = nil
        realtime.reset()
        feedStatus = .none
        cancelWalkingRefinement(clearCache: true)
        resetRideState()
        isShowingPicker = false
        refresh()
    }

    func openPicker() {
        isShowingPicker = true
    }

    // MARK: - Destination offers

    func rankedOffers(to destinationStopIndex: Int) -> [JourneyOffer] {
        var offers = JourneyPlanner.directOffers(
            store: store,
            from: userCoordinate,
            to: destinationStopIndex,
            now: now
        )

        guard !offers.isEmpty else { return [] }

        let calendar = TransitClock.calendar
        let hour = calendar.component(.hour, from: now)
        let weekday = calendar.component(.weekday, from: now)
        let weekend = weekday == 1 || weekday == 7
        let destination = store.stop(at: destinationStopIndex)

        for index in offers.indices {
            let offer = offers[index]
            let route = store.route(at: offer.routeIndex)
            let routeID = route?.id ?? ""
            let features = PreferenceFeatures(
                hour: hour,
                isWeekend: weekend,
                modeAffinity: history.modeAffinity(mode: route?.mode.rawValue ?? "", hour: hour, weekend: weekend),
                routeAffinity: history.routeAffinity(routeID: routeID, hour: hour, weekend: weekend),
                stopAffinity: history.stopAffinity(stopID: destination?.id ?? "", hour: hour, weekend: weekend),
                familiarity: history.familiarity,
                waitMinutes: max(0, offer.departure.timeIntervalSince(now) / 60),
                rideMinutes: Double(offer.rideMinutes),
                walkMinutes: Double(offer.walkMinutes),
                transfers: 0,
                recency: history.recency(routeID: routeID)
            )
            offers[index].score = scorer.score(features)
        }

        return offers.sorted {
            if abs($0.score - $1.score) > 0.0001 {
                return $0.score > $1.score
            }
            if $0.departure != $1.departure {
                return $0.departure < $1.departure
            }
            return $0.rideMinutes < $1.rideMinutes
        }
    }

    func use(offer: JourneyOffer) {
        recordTrip(
            routeIndex: offer.routeIndex,
            direction: offer.direction,
            boardingStopIndex: offer.boardingStopIndex,
            destinationStopIndex: offer.destinationStopIndex
        )
        applySelection(
            routeIndex: offer.routeIndex,
            directionID: offer.directionID,
            stopIndex: offer.boardingStopIndex,
            destinationStopIndex: offer.destinationStopIndex
        )
    }

    private func recordTrip(
        routeIndex: Int,
        direction: Int,
        boardingStopIndex: Int,
        destinationStopIndex: Int
    ) {
        guard let route = store.route(at: routeIndex),
              let boarding = store.stop(at: boardingStopIndex),
              let destination = store.stop(at: destinationStopIndex) else { return }
        history.record(TravelEvent(
            date: Date(),
            routeID: route.id,
            direction: direction,
            boardingStopID: boarding.id,
            destinationStopID: destination.id,
            mode: route.mode.rawValue
        ))
    }

    // MARK: - Waiting / riding

    func toggleWaiting() {
        isWaiting.toggle()
        waitingTask?.cancel()
        waitingTask = nil
        if isWaiting {
            let delay = tiredAfter
            waitingTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.isWaiting else { return }
                self.avatarTired = true
            }
        } else {
            avatarTired = false
        }
        updateRefreshLoop()
    }

    func toggleRiding() {
        if isRiding {
            endTrip()
        } else {
            startTrip()
        }
    }

    /// Starts navigation for the selected journey (or the nearest vehicle when
    /// only a line is tracked). The pure `TripNavigator` takes over from the
    /// first refresh and drives the navigation card, reminders and activity.
    func startTrip() {
        guard !isRiding else { return }
        if let journey = selectedJourney, !LiveCapability.supportsTripActivity(journey) {
            return
        }
        if let journey = selectedJourney {
            logDecisionIfNeeded(for: journey, source: .followed)
        }
        // When a journey is previewed, follow the live vehicle named in the
        // focused leg's ETA. A journey whose current leg has no live vehicle
        // still follows its schedule; "nearest" is only for line tracking.
        let journey = selectedJourney
        let matched: LiveVehicle? = journey.flatMap { journey -> LiveVehicle? in
            guard let live = liveArrival(forJourney: journey) else { return nil }
            return vehicles.first { $0.id == live.id } ?? vehicles.first { $0.id == live.vehicleID }
        }
        let target: LiveVehicle?
        if journey != nil {
            target = matched
        } else {
            target = nearestVehicle()
            guard target != nil else { return }
        }
        focusVehicleID = target?.id
        lastFocusVehicle = target
        focusMissingSince = nil
        isRiding = true
        rideStartedWall = Date()
        isWaiting = false
        avatarTired = false
        waitingTask?.cancel()
        waitingTask = nil

        // Start navigation from the beginning of the chosen journey.
        manualFocusedLegID = nil
        tripProgress = nil
        tripNavigator = nil
        navigationInstruction = nil
        lastAutomaticProgressKey = nil
        refresh()

        // Permission is requested only when the rider actually starts a trip,
        // not at launch.
        requestNotificationPermissionIfNeeded()
        scheduleLeaveNotificationIfNeeded()
        startRideTracking()
        updateRefreshLoop()
    }

    /// Ends the trip immediately. The UI asks for confirmation before calling
    /// this when the rider has not arrived yet.
    func endTrip() {
        guard isRiding || tripNavigator != nil || tripProgress != nil else { return }
        isRiding = false
        focusVehicleID = nil
        lastFocusVehicle = nil
        focusMissingSince = nil
        walkingRerouteTask?.cancel()
        walkingRerouteTask = nil
        lastWalkingRerouteAt = nil
        stopRideTracking()
        updateRefreshLoop()
        publishWidgetPayload()
    }

    /// Applies the next departure offered after a missed bus: moves the
    /// missed ride leg (and any later legs) onto that trip and resumes waiting.
    func useNextDeparture() {
        guard isRiding,
              let offer = tripNavigator?.missedBus,
              let current = selectedJourney,
              let nextDeparture = offer.nextDeparture,
              let legIndex = current.legs.firstIndex(where: { $0.id == offer.rideLegID }),
              current.legs.indices.contains(legIndex) else { return }
        let oldRide = current.legs[legIndex]
        guard oldRide.kind == .ride,
              let routeIndex = oldRide.routeIndex,
              let direction = oldRide.direction,
              let boardingStopIndex = oldRide.boardingStopIndex,
              let alightingStopIndex = oldRide.alightingStopIndex else { return }

        let seconds = TransitClock.secondsSinceMidnight(nextDeparture)
        let mask = TransitClock.dayMask(for: nextDeparture)
        guard let next = store.nextRide(
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            alightingStopIndex: alightingStopIndex,
            after: seconds - 1,
            mask: mask,
            maxWait: 3 * 60 * 60
        ) else { return }
        let newDeparture = TransitClock.date(secondsSinceMidnight: next.boarding.arrival, on: nextDeparture)
        let newArrival = TransitClock.date(secondsSinceMidnight: next.alighting.arrival, on: nextDeparture)
        let stopCount = max(0, next.alightingPosition - next.boardingPosition)
        let newLeg = TransitJourneyLeg.ride(
            id: oldRide.id,
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            alightingStopIndex: alightingStopIndex,
            departure: newDeparture,
            arrival: newArrival,
            minutes: next.rideMinutes,
            stopCount: stopCount,
            routeShortName: oldRide.routeShortName ?? store.route(at: routeIndex)?.shortName ?? "",
            headsign: oldRide.headsign ?? next.trip.headsign,
            mode: oldRide.mode ?? store.route(at: routeIndex)?.mode ?? .bus,
            coordinates: oldRide.coordinates
        )
        // `replacingRide` works on the full legs list, not only ride legs, so
        // a leading access walk or transfer walk is never overwritten.
        let updated = current.replacingRide(at: legIndex, with: newLeg)
        selectedJourney = updated
        if let index = transitJourneys.firstIndex(where: { $0.id == updated.id }) {
            transitJourneys[index] = updated
        }
        if let index = scheduledTransitJourneys.firstIndex(where: { $0.id == updated.id }) {
            scheduledTransitJourneys[index] = scheduledTransitJourneys[index]
                .replacingRide(at: legIndex, with: newLeg)
        }
        // Forget the missed bus and wait for the newly selected departure.
        focusVehicleID = nil
        lastFocusVehicle = nil
        focusMissingSince = nil
        if var state = tripNavigator {
            state.missedBus = nil
            state.phase = .waitingAtStop
            state.rideDelay = 0
            state.vehicleWasNearBoardingStop = false
            state.nearBoardingStop = true
            state.stopsRemaining = nil
            state.didAlertNextStop = false
            state.isOffRoute = false
            state.distanceFromWalkRoute = nil
            state.walkLegID = nil
            tripNavigator = state
        }
        tripProgress = nil
        navigationInstruction = nil
        lastAutomaticProgressKey = nil
        if directionsOverlay != nil {
            directionsOverlay = buildDirectionsOverlay(for: updated)
        }
        mapFocusToken += 1
        refresh()
        scheduleLeaveNotificationIfNeeded()
    }

    // MARK: - Live Activity

    private func startRideTracking() {
        locationProvider.beginTripTracking()
        refreshLiveActivity(at: currentDate())
    }

    private func stopRideTracking() {
        tripProgress = nil
        tripNavigator = nil
        navigationInstruction = nil
        lastAutomaticProgressKey = nil
        manualFocusedLegID = nil
        rideStartedWall = nil
        cancelLeaveNotification()
        trip.endLiveActivity()
        locationProvider.endTripTracking()
        // If the route/directions card is still open, endTripTracking drops
        // back to foreground-only tracking; otherwise the radio idles.
        updateLocationTracking()
    }

    /// Called after every refresh and when riding starts. The coordinator owns
    /// the throttled ActivityKit lifecycle; the model decides when the trip has
    /// reached its destination so background location can stop.
    private func refreshLiveActivity(at current: Date) {
        // A tap on the Live Activity "End trip" button writes a one-shot
        // App Group request. Consume it once; only a request made after this
        // trip started may end the current trip.
        if let requestedAt = TripEndRequest.consume() {
            if let started = rideStartedWall,
               requestedAt >= started.addingTimeInterval(-1),
               isRiding || tripNavigator != nil || tripProgress != nil {
                endTrip()
                return
            }
        }
        let arrived = trip.updateLiveActivity(
            payload: activityPayload(at: current),
            at: current
        )
        if arrived {
            // Keep the arrival card visible briefly, then the system dismisses
            // it; stop using background location now.
            locationProvider.endTripTracking()
        }
        // Saved places, next departures and the current trip live in one
        // versioned App Group payload. This is a no-op when nothing changed.
        publishWidgetPayload()
    }

    // MARK: - Widget payload

    /// Builds the shared widget payload from the model's current state. Pure
    /// inputs let tests cover the mapping without a running app.
    private func makeWidgetPayload(at current: Date) -> WidgetPayload {
        let lastKnown = SharedLocationStore.lastKnown()
            ?? userCoordinate.map {
                SharedLocation(latitude: $0.latitude, longitude: $0.longitude, updatedAt: current)
            }
        let trip = WidgetPayloadPublisher.makeCurrentTrip(
            isRiding: isRiding,
            journey: selectedJourney,
            rideIndex: tripProgress?.rideIndex ?? 0,
            navigation: navigationInstruction,
            destinationName: selectedJourney.map { tripDestinationName(for: $0) } ?? "",
            store: store,
            stopsRemaining: tripNavigator?.stopsRemaining,
            now: current
        )
        return WidgetPayloadPublisher.makePayload(
            savedPlaces: savedPlacesModel.places,
            lastKnown: lastKnown,
            store: store,
            now: current,
            currentTrip: trip
        )
    }

    /// Writes the payload to the App Group and reloads every widget timeline
    /// only when the visible content changed (or on launch/reset via `force`).
    @discardableResult
    func publishWidgetPayload(force: Bool = false) -> Bool {
        let payload = makeWidgetPayload(at: currentDate())
        if !force,
           let lastPublishedWidgetPayload,
           lastPublishedWidgetPayload.hasSameContent(as: payload) {
            return false
        }
        WidgetPayloadStore.save(payload)
        WidgetCenter.shared.reloadAllTimelines()
        lastPublishedWidgetPayload = payload
        AppLog.widget.debug(
            "Widget payload published: places=\(payload.savedPlaces.count, privacy: .public) departures=\(payload.nextDepartures.count, privacy: .public) trip=\(payload.currentTrip != nil, privacy: .public)"
        )
        return true
    }

    /// Builds the one payload both the Live Activity and the watch render from
    /// the current `TripProgress` leg. Any ride mode is allowed; only a current
    /// ANM surface bus can supply live ETA/stops-away data.
    private func activityPayload(at current: Date) -> TripActivityPayload? {
        guard isRiding,
              let journey = selectedJourney,
              let progress = tripProgress,
              let ride = TripActivityBuilder.currentRide(for: journey, progress: progress) else {
            return nil
        }
        let destinationName = tripDestinationName(for: journey)
        let live = liveArrival(
            for: ride,
            notBefore: earliestCatch(for: ride, in: journey),
            walkMinutesBefore: walkMinutesBefore(ride, in: journey)
        )
        return TripCoordinator.activityPayload(
            journey: journey,
            progress: progress,
            store: store,
            destinationName: destinationName,
            live: live,
            stopsRemaining: tripNavigator?.stopsRemaining ?? rideProgress?.stopsRemaining,
            at: current,
            navigation: navigationInstruction
        )
    }

    // MARK: - Local notifications

    private func requestNotificationPermissionIfNeeded() {
        guard trip.remindersEnabled else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let granted = await self.trip.requestAuthorizationIfNeeded()
            guard !Task.isCancelled else { return }
            if granted {
                self.scheduleLeaveNotificationIfNeeded()
            }
        }
    }

    /// One reminder for every upcoming ride leg, only while the rider is
    /// explicitly following a trip and reminders are enabled. The scheduler
    /// keeps a fixed pending request per leg, ignores ETA drift under two
    /// minutes and only replaces pending requests silently on bigger shifts
    /// or a meaningful event change.
    private func scheduleLeaveNotificationIfNeeded() {
        let current = currentDate()
        guard isRiding, trip.remindersEnabled, trip.notificationsAuthorized,
              let journey = selectedJourney else {
            cancelLeaveNotification()
            return
        }
        var etas: [String: LiveBusArrival] = [:]
        for leg in journey.rideLegs {
            if let live = liveArrival(
                for: leg,
                notBefore: earliestCatch(for: leg, in: journey),
                walkMinutesBefore: walkMinutesBefore(leg, in: journey)
            ) {
                etas[leg.id] = live
            }
        }

        // Per-leg leave/arriving reminders stop at arrival; one-shot alerts
        // for major navigation events are derived from the pure state and
        // deduplicated by their stable identifiers.
        let legPlans = TripCoordinator.notificationPlans(
            journey: journey,
            progress: tripProgress,
            store: store,
            liveETA: etas,
            now: current
        )
        let eventPlans: [TripNotificationPlan]
        if let state = tripNavigator {
            eventPlans = TripNotificationPlanner.eventPlans(
                for: journey,
                state: state,
                store: store,
                destinationName: tripDestinationName(for: journey),
                now: current
            )
        } else {
            eventPlans = []
        }
        trip.reconcileReminders(plans: legPlans + eventPlans, now: current)
    }

    private func cancelLeaveNotification() {
        trip.cancelReminders()
    }

    /// Keeps the followed vehicle in step with `TripProgress`. When the trip
    /// advances to a scheduled leg, there is no vehicle to keep; when it
    /// advances to another live bus, the new leg's arrival is adopted before
    /// the stale-feed fallback can stop the trip.
    private func syncFocusVehicleWithCurrentLeg() {
        guard isRiding,
              let journey = selectedJourney,
              let progress = tripProgress,
              journey.rideLegs.indices.contains(progress.rideIndex) else { return }
        let ride = journey.rideLegs[progress.rideIndex]
        guard let live = liveArrival(
            for: ride,
            notBefore: earliestCatch(for: ride, in: journey),
            walkMinutesBefore: walkMinutesBefore(ride, in: journey)
        ) else {
            // While on board, the live ETA for the boarding stop is gone but
            // the same vehicle may still be on the line: keep it so get-off
            // progress survives. A scheduled leg has no matching live vehicle.
            if let focusVehicleID,
               let current = vehicles.first(where: { $0.id == focusVehicleID }),
               current.routeIndex == ride.routeIndex,
               current.isRealtime {
                lastFocusVehicle = current
                focusMissingSince = nil
                return
            }
            focusVehicleID = nil
            lastFocusVehicle = nil
            focusMissingSince = nil
            return
        }
        guard let vehicle = vehicles.first(where: { $0.id == live.id })
                ?? vehicles.first(where: { $0.id == live.vehicleID }) else {
            focusVehicleID = nil
            lastFocusVehicle = nil
            focusMissingSince = nil
            return
        }
        focusVehicleID = vehicle.id
        lastFocusVehicle = vehicle
        focusMissingSince = nil
    }

    private func nearestVehicle() -> LiveVehicle? {
        guard !vehicles.isEmpty else { return nil }
        guard let userCoordinate else { return vehicles.first }
        return vehicles.min {
            distance($0.coordinate, userCoordinate) < distance($1.coordinate, userCoordinate)
        }
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private func resetRideState() {
        isWaiting = false
        avatarTired = false
        isRiding = false
        focusVehicleID = nil
        lastFocusVehicle = nil
        focusMissingSince = nil
        waitingTask?.cancel()
        waitingTask = nil
        walkingRerouteTask?.cancel()
        walkingRerouteTask = nil
        lastWalkingRerouteAt = nil
        cancelLeaveNotification()
        stopRideTracking()
    }

    // MARK: - Refresh

    func refresh() {
        updateLocationTimeout()
        updateLocationTracking()
        defer { updateRefreshLoop() }

        let current = currentDate()
        now = current
        // Update the current leg before choosing the highlighted route,
        // vehicles and camera frame for this tick.
        advanceTripProgress(at: current)
        defer { refreshLiveActivity(at: current) }

        guard let routeIndex = selectedRouteIndex,
              let route = store.route(at: routeIndex),
              let direction = selectedDirection else {
            vehicles = []
            nextArrivalDate = nil
            feedStatus = selectedRouteIndex == nil ? .none : .timetable
            return
        }

        if LiveCapability.supports(route) {
            requestRealtimeIfNeeded()
        }

        rebuildVehicles(route: route, routeIndex: routeIndex, direction: direction, current: current)
        appendJourneyVehicles()
        syncFocusVehicleWithCurrentLeg()
        updateNextArrival(routeIndex: routeIndex, direction: direction, current: current)

        if ProcessInfo.processInfo.environment["DEMO_BOARD"] == "1",
           !didAutoBoard,
           !isRiding,
           vehicles.contains(where: { $0.isRealtime }) {
            // Live vehicles arrive asynchronously, so boarding is deferred
            // until the first refresh that actually has a bus to board.
            didAutoBoard = true
            toggleRiding()
        }

        if let focusVehicleID {
            if let focused = vehicles.first(where: { $0.id == focusVehicleID }) {
                lastFocusVehicle = focused
                focusMissingSince = nil
            } else if let lastFocusVehicle, lastFocusVehicle.id == focusVehicleID {
                // Keep following the last known position across feed gaps;
                // a single missed poll is 15 s wide, so allow ~3 polls.
                if focusMissingSince == nil {
                    focusMissingSince = Date()
                }
                vehicles.append(lastFocusVehicle)
                if let since = focusMissingSince,
                   Date().timeIntervalSince(since) > realtime.interval * 3 {
                    isRiding = false
                    self.focusVehicleID = nil
                    self.lastFocusVehicle = nil
                    focusMissingSince = nil
                    stopRideTracking()
                }
            } else {
                isRiding = false
                self.focusVehicleID = nil
                focusMissingSince = nil
                stopRideTracking()
            }
        }
    }

    private func rebuildVehicles(
        route: TransitRoute,
        routeIndex: Int,
        direction: RouteDirection,
        current: Date
    ) {
        let mask = TransitClock.dayMask(for: current)
        let seconds = TransitClock.secondsSinceMidnight(current)

        var result: [LiveVehicle] = []

        if LiveCapability.supports(route), let snapshot = realtime.snapshot {
            let externalRouteID = route.id.hasPrefix("ANM:") ? String(route.id.dropFirst(4)) : route.id
            let onRoute = snapshot.vehicles.filter { $0.routeID == externalRouteID }
            for vehicle in onRoute where vehicle.direction == nil || vehicle.direction == direction.direction {
                let trip = matchedLiveTrip(for: vehicle, routeIndex: routeIndex, direction: direction.direction)
                result.append(LiveVehicle(
                    id: "live-\(vehicle.id)",
                    coordinate: vehicle.coordinate,
                    bearing: vehicle.bearing,
                    routeIndex: routeIndex,
                    direction: vehicle.direction ?? direction.direction,
                    trip: trip,
                    label: vehicle.label,
                    isRealtime: true,
                    currentStopSequence: vehicle.currentStopSequence
                ))
            }

            if snapshot.fetchedAt.timeIntervalSinceNow > -120 {
                // A successful poll is authoritative even when the line has
                // no bus reporting right now (e.g. outside service hours).
                vehicles = result
                feedStatus = .live(snapshot.fetchedAt)
                return
            }
        }

        // Timetable estimates for lines without a live feed (or outside service).
        let active = store.activeTrips(
            routeIndex: routeIndex,
            direction: direction.direction,
            at: seconds,
            mask: mask
        )

        for trip in active.prefix(12) {
            guard let coordinate = store.position(of: trip, at: seconds) else { continue }
            result.append(LiveVehicle(
                id: "sched-\(trip.id)",
                coordinate: coordinate,
                bearing: nil,
                routeIndex: routeIndex,
                direction: direction.direction,
                trip: trip,
                label: nil,
                isRealtime: false,
                currentStopSequence: nil
            ))
        }

        vehicles = result

        if !LiveCapability.supports(route) {
            feedStatus = .timetable
        } else if realtime.isFetching && realtime.snapshot == nil {
            feedStatus = .connecting
        } else if realtime.lastError {
            feedStatus = .error
        } else {
            feedStatus = .timetable
        }
    }

    /// Adds live vehicles for every ANM road leg of the selected journey, not
    /// just the line currently highlighted. Each vehicle keeps its own
    /// `routeIndex`, so the map tints it with that leg's colour and label.
    ///
    /// A bus that has already passed the rider's boarding stop is skipped: the
    /// rider cannot catch it, so drawing it as "their" bus would be misleading.
    private func appendJourneyVehicles() {
        guard let journey = selectedJourney,
              let snapshot = realtime.snapshot else { return }

        var seen = Set(vehicles.map(\.id))
        let now = Date()

        // While following a trip, live vehicles follow the focused/current leg;
        // other legs' buses stay off the map until the trip advances.
        let legs: [TransitJourneyLeg]
        if isRiding, let focused = resolvedFocusedLeg(in: journey) {
            legs = [focused]
        } else {
            legs = journey.rideLegs
        }

        for leg in legs where LiveCapability.supports(leg, store: store) {
            guard let routeIndex = leg.routeIndex,
                  let direction = leg.direction,
                  let route = store.route(at: routeIndex),
                  LiveCapability.supports(route) else { continue }

            let externalRouteID = route.id.hasPrefix("ANM:")
                ? String(route.id.dropFirst(4))
                : route.id

            for vehicle in snapshot.vehicles where vehicle.routeID == externalRouteID {
                if let vehicleDirection = vehicle.direction, vehicleDirection != direction {
                    continue
                }
                if let timestamp = vehicle.timestamp,
                   now.timeIntervalSince(timestamp) > 120 {
                    continue
                }

                let trip = matchedLiveTrip(for: vehicle, routeIndex: routeIndex, direction: direction)
                if let trip,
                   let boardingPosition = trip.stops.firstIndex(where: {
                       $0.stopIndex == leg.boardingStopIndex
                   }) {
                    // The feed's current_stop_sequence is 1-based.
                    if let sequence = vehicle.currentStopSequence,
                       sequence - 1 > boardingPosition {
                        continue
                    }
                }

                let id = "live-\(vehicle.id)"
                guard !seen.contains(id) else { continue }
                seen.insert(id)
                vehicles.append(LiveVehicle(
                    id: id,
                    coordinate: vehicle.coordinate,
                    bearing: vehicle.bearing,
                    routeIndex: routeIndex,
                    direction: vehicle.direction ?? direction,
                    trip: trip,
                    label: vehicle.label,
                    isRealtime: true,
                    currentStopSequence: vehicle.currentStopSequence
                ))
            }
        }
    }

    private func updateNextArrival(
        routeIndex: Int,
        direction: RouteDirection,
        current: Date
    ) {
        guard let stopIndex = selectedStopIndex else {
            nextArrivalDate = nil
            return
        }

        let mask = TransitClock.dayMask(for: current)
        let seconds = TransitClock.secondsSinceMidnight(current)

        guard let next = store.nextArrival(
            routeIndex: routeIndex,
            direction: direction.direction,
            stopIndex: stopIndex,
            after: seconds,
            mask: mask
        ) else {
            nextArrivalDate = nil
            return
        }

        nextArrivalDate = arrivalDate(
            for: next.trip,
            scheduledSeconds: next.arrival,
            stopIndex: stopIndex,
            current: current
        )

        if avatarTired, let nextArrivalDate, nextArrivalDate.timeIntervalSince(current) < 60 {
            avatarTired = false
        }
    }

    /// Applies ANM realtime delays when the feed covers this trip and stop.
    private func arrivalDate(
        for trip: TripSchedule,
        scheduledSeconds: Int,
        stopIndex: Int,
        current: Date
    ) -> Date {
        LiveArrivalCalculator.arrivalDate(
            for: trip,
            scheduledSeconds: scheduledSeconds,
            stopIndex: stopIndex,
            current: current,
            snapshot: realtime.snapshot,
            store: store
        )
    }

    // MARK: - Realtime polling

    private func requestRealtimeIfNeeded() {
        // The coordinator never polls in the background unless a trip is being
        // followed, so an idle backgrounded app does no network or join work.
        realtime.pollIfNeeded(
            now: Date(),
            isSceneActive: isSceneActive,
            isRiding: isRiding,
            rerankKey: { [weak self] snapshot in
                self?.realtimeRerankKey(for: snapshot) ?? 0
            },
            onFinish: { [weak self] outcome in
                guard let self else { return }
                switch outcome {
                case .snapshot(let snapshot, let rerankKeyChanged):
                    self.lastFeedUpdate = snapshot.fetchedAt
                    #if DEBUG
                    // Joining GTFS-RT trips to the bundle is CPU work and does
                    // not belong on the main actor at 15-second cadence.
                    let store = self.store
                    Task.detached(priority: .utility) {
                        ANMRealtimeClient.logJoinStats(snapshot: snapshot, store: store)
                    }
                    #endif
                    // Re-rank only when a live ETA that affects the list moved
                    // by at least 30 s; a new poll id with the same prediction
                    // is a no-op for the planner.
                    if rerankKeyChanged {
                        self.rerankTransitJourneys()
                    }
                    self.scheduleLeaveNotificationIfNeeded()
                case .failure:
                    break
                }
                self.refresh()
            }
        )
        if realtime.isFetching && realtime.snapshot == nil && feedStatus == .none {
            feedStatus = .connecting
        }
    }

    /// Cheap signature of the live ETAs that actually affect re-ranking
    /// (single-ride bus journeys). Expected times are bucketed to 30 seconds.
    private func realtimeRerankKey(for snapshot: ANMRealtimeSnapshot?) -> Int {
        RealtimeRerankSignature.make(
            journeys: scheduledTransitJourneys,
            store: store,
            now: now,
            snapshot: snapshot
        ) { [self] leg, notBefore, walkMinutes in
            liveArrival(
                for: leg,
                notBefore: notBefore,
                walkMinutesBefore: walkMinutes,
                from: snapshot,
                reference: now
            )
        }
    }

    /// Starts, slows or stops the model clock. There is no timer at all when
    /// the map is idle, which is the primary idle-battery guarantee.
    private func updateRefreshLoop() {
        let cadence = RefreshLoopPolicy.cadence(
            isRiding: isRiding,
            tripArrived: tripProgress?.phase == .arrived,
            isWaiting: isWaiting,
            hasRouteActivity: hasRouteContext,
            isSceneActive: isSceneActive
        )
        guard cadence != refreshCadence || (cadence != .idle && refreshTask == nil) else { return }
        refreshTask?.cancel()
        refreshTask = nil
        refreshCadence = cadence
        guard let interval = cadence.interval else {
            #if DEBUG
            AppLog.refreshSignposter.emitEvent("Refresh loop idle")
            #endif
            return
        }
        #if DEBUG
        AppLog.refreshSignposter.emitEvent("Refresh loop active")
        #endif
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
                guard let self else { return }
                guard self.refreshCadence == cadence else { return }
                let tick = AppLog.refreshSignposter.beginInterval("Refresh tick")
                self.refresh()
                AppLog.refreshSignposter.endInterval("Refresh tick", tick)
            }
        }
    }

    deinit {
        refreshTask?.cancel()
        waitingTask?.cancel()
        directionsTask?.cancel()
    }

    // MARK: - SwiftUI preview

    /// Builds a fully populated model without location permissions, timers or
    /// network access so the live map renders inside Xcode previews.
    private func configurePreview() {
        // A fixed midday timetable keeps SwiftUI previews deterministic instead
        // of depending on the time the preview happens to render.
        var components = TransitClock.calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = 12
        components.minute = 0
        now = TransitClock.calendar.date(from: components) ?? Date()
        locationState = .demo

        let routeIndex = store.routes.firstIndex { $0.shortName == "151" && $0.mode.isRoadTransit }
            ?? store.routes.firstIndex { $0.mode.isRoadTransit }
        guard var routeIndex else { return }

        let directions = store.directions(for: routeIndex)
        guard var direction = directions.max(by: { $0.stopIndices.count < $1.stopIndices.count }),
              direction.stopIndices.count >= 4 else { return }

        selectedRouteIndex = routeIndex
        selectedDirectionID = direction.id
        journeyRouteIndex = routeIndex

        let stopIndices = direction.stopIndices
        let originIndex = stopIndices[stopIndices.count / 5]
        let destinationIndex = stopIndices[(stopIndices.count * 3) / 5]
        if let origin = store.stop(at: originIndex) {
            selectedStopIndex = originIndex
            userCoordinate = origin.coordinate
            userHorizontalAccuracy = 35
        }
        if let destinationStop = store.stop(at: destinationIndex) {
            trackedDestinationIndex = destinationIndex
            let destination = RoutePlace.stop(destinationStop, index: destinationIndex)
            searchedPlace = destination
            destinationPlace = destination
            directionsMode = .transit

            let origin = userCoordinate ?? destinationStop.coordinate
            transitJourneys = TransitJourneyPlanner.plan(
                store: store,
                origin: origin,
                destination: destination,
                now: now,
                decisions: decisions,
                savedPlaces: savedPlaces,
                scorer: scorer
            )
            if let first = transitJourneys.first {
                selectedJourney = first
                directionsOverlay = JourneyOverlayBuilder.makeOverlay(
                    for: first,
                    walkingRoutes: [:],
                    store: store
                )

                // Align the simulated buses and the highlighted line with the
                // bus the itinerary actually boards, so the preview is
                // internally consistent.
                if let ride = first.primaryRide,
                   let rideRoute = ride.routeIndex,
                   let rideDirection = ride.direction,
                   let matching = store.directions(for: rideRoute).first(where: { $0.direction == rideDirection }) {
                    routeIndex = rideRoute
                    direction = matching
                    selectedRouteIndex = rideRoute
                    selectedDirectionID = matching.id
                    selectedStopIndex = ride.boardingStopIndex
                    trackedDestinationIndex = ride.alightingStopIndex
                }
            }
        }

        feedStatus = .live(Date())
        lastFeedUpdate = Date()
        nextArrivalDate = Date().addingTimeInterval(240)

        let shape = direction.shape
        let lineName = store.routes[routeIndex].shortName
        if shape.count > 6 {
            let a = shape[shape.count / 3]
            let b = shape[(shape.count * 2) / 3]
            vehicles = [
                LiveVehicle(
                    id: "preview-1",
                    coordinate: a,
                    bearing: nil,
                    routeIndex: routeIndex,
                    direction: direction.direction,
                    trip: nil,
                    label: "\(lineName)1",
                    isRealtime: true,
                    currentStopSequence: nil
                ),
                LiveVehicle(
                    id: "preview-2",
                    coordinate: b,
                    bearing: nil,
                    routeIndex: routeIndex,
                    direction: direction.direction,
                    trip: nil,
                    label: "\(lineName)2",
                    isRealtime: true,
                    currentStopSequence: nil
                ),
            ]
        }
    }

    // MARK: - Clock

    private func configureDemoClock() {
        guard let raw = ProcessInfo.processInfo.environment["DEMO_TIME"] else { return }
        let parts = raw.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return }
        let calendar = TransitClock.calendar
        guard let base = calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: Date()
        ) else { return }
        demoBaseDate = base
        demoBaseWall = Date()
    }

    private func currentDate() -> Date {
        guard let base = demoBaseDate, let wall = demoBaseWall else { return Date() }
        return base.addingTimeInterval(Date().timeIntervalSince(wall))
    }

    // MARK: - Debug harness (env-var driven)

    /// Two stable saved places for the saved-list UI tests and screenshots.
    private func seedDemoSavedPlaces() {
        let wanted = [("DANTE", "Dante"), ("GARIBALDI", "Garibaldi")]
        for (needle, name) in wanted {
            guard let index = store.stops.firstIndex(where: {
                $0.name.caseInsensitiveCompare(needle) == .orderedSame
            }) else { continue }
            let stop = store.stops[index]
            guard !savedPlacesModel.places.contains(where: { $0.stopID == stop.id }) else { continue }
            savedPlacesModel.beginNaming(.stop(stop, index: index))
            savedPlacesModel.commitPendingName(entered: name)
        }
    }

    private func applyDebugFlags() {
        let environment = ProcessInfo.processInfo.environment

        if let rawOrigin = environment["DEMO_ORIGIN"] {
            let parts = rawOrigin.split(separator: ",")
            if parts.count == 2,
               let latitude = Double(parts[0]),
               let longitude = Double(parts[1]) {
                userCoordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                userHorizontalAccuracy = 35
                locationState = .demo
            }
        }

        if let routeName = environment["DEMO_ROUTE"] {
            let matches = store.routes.indices.filter {
                store.routes[$0].shortName.caseInsensitiveCompare(routeName) == .orderedSame
            }
            let routeIndex = matches.first(where: { store.routes[$0].mode.isRoadTransit }) ?? matches.first
            if let routeIndex {
                let directions = store.directions(for: routeIndex)
                if let direction = directions.max(by: { $0.stopIndices.count < $1.stopIndices.count }) {
                    let stopIndex = demoStopIndex(
                        named: environment["DEMO_STOP"],
                        in: direction
                    )
                    applySelection(routeIndex: routeIndex, directionID: direction.id, stopIndex: stopIndex)
                }
            }
        }

        if environment["DEMO_PLANNER"] == "1" {
            openSearch()
        }

        if environment["DEMO_PICKER"] == "1" {
            isShowingPicker = true
        }

        if environment["DEMO_SEARCH"] == "1" {
            openSearch()
        }

        if let placeName = environment["DEMO_PLACE"],
           let placeIndex = store.stops.indices.first(where: {
               store.stops[$0].name.localizedCaseInsensitiveContains(placeName)
           }) {
            selectPlace(.stop(store.stops[placeIndex], index: placeIndex))
        }

        if let modeName = environment["DEMO_DIRECTIONS_MODE"] {
            let mode = TravelMode(rawValue: modeName.lowercased())
                ?? (modeName.lowercased() == "bike" ? .cycling : nil)
                ?? (modeName.lowercased() == "walk" ? .walking : nil)
            if let mode {
                directionsMode = mode
            }
        }

        pendingDemoJourneyRoute = environment["DEMO_DIRECTIONS_ROUTE"]

        if let destinationName = environment["DEMO_DIRECTIONS"],
           let destinationIndex = store.stops.indices.first(where: {
               store.stops[$0].name.localizedCaseInsensitiveContains(destinationName)
           }) {
            let stop = store.stops[destinationIndex]
            setDestination(.stop(stop, index: destinationIndex))
            if environment["DEMO_DIRECTIONS_SHEET"] == "0" {
                isShowingDirections = false
            }
        }

        if let destinationName = environment["DEMO_DESTINATION"],
           let destinationIndex = store.stops.indices.first(where: {
               store.stops[$0].name.localizedCaseInsensitiveContains(destinationName)
           }) {
            debugDestinationIndex = destinationIndex
            let destination = store.stops[destinationIndex]
            let start = Date()
            let offers = rankedOffers(to: destinationIndex)
            let elapsed = Date().timeIntervalSince(start) * 1000
            let summary = offers.prefix(4).map { offer -> String in
                let name = store.route(at: offer.routeIndex)?.shortName ?? "?"
                return "\(name) \(String(format: "%.2f", offer.score))"
            }.joined(separator: ", ")
            AppLog.personalisation.debug(
                "Offers for \(destination.name, privacy: .private): \(offers.count, privacy: .public) total (Core ML: \(self.scorer.isUsingCoreML, privacy: .public)) in \(elapsed, privacy: .public) ms; top: \(summary, privacy: .private)"
            )
        }
    }

    /// Attaches a live vehicle to its scheduled trip only when the scheduled
    /// geometry still describes where the vehicle is. A mismatch means the run
    /// was reassigned or diverted; showing its countdown against an unrelated
    /// shape would be worse than showing the vehicle without an ETA.
    private func matchedLiveTrip(
        for vehicle: RealtimeVehicle,
        routeIndex: Int,
        direction: Int
    ) -> TripSchedule? {
        guard let trip = vehicle.tripID.flatMap({ store.trip(externalID: $0) }) else { return nil }
        guard trip.routeIndex == routeIndex, trip.direction == direction else { return nil }
        guard store.tripShapeMatches(trip, coordinate: vehicle.coordinate) else {
            #if DEBUG
            AppLog.realtime.debug(
                "Shape mismatch: vehicle \(vehicle.id, privacy: .private) is off trip \(trip.externalID, privacy: .private)"
            )
            #endif
            return nil
        }
        return trip
    }

    private func demoStopIndex(named name: String?, in direction: RouteDirection) -> Int {
        if let name,
           let match = direction.stopIndices.first(where: {
               store.stop(at: $0)?.name.localizedCaseInsensitiveContains(name) == true
           }) {
            return match
        }
        let reference = userCoordinate ?? JourneyPlanner.naplesCenter
        return direction.stopIndices.min { a, b in
            guard let stopA = store.stop(at: a), let stopB = store.stop(at: b) else { return false }
            return distance(stopA.coordinate, reference) < distance(stopB.coordinate, reference)
        } ?? direction.stopIndices.first ?? 0
    }
}
