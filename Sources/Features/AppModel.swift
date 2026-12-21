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
    let history: TravelHistory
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

    var dataFreshness: TransitFreshness {
        TransitFreshness(generated: store.generated, serviceEnd: store.serviceEnd)
    }

    /// Latest accepted location fix. Setting it also remembers the position so
    /// the marker can stay on the last known spot if a fix briefly disappears.
    var userCoordinate: CLLocationCoordinate2D? {
        get { locationTracking.userCoordinate }
        set { locationTracking.setUserCoordinate(newValue) }
    }
    /// Last position the app actually knows, retained while `userCoordinate`
    /// is briefly nil (for example between updates).
    var retainedUserCoordinate: CLLocationCoordinate2D? {
        locationTracking.retainedUserCoordinate
    }
    /// Latest fix metrics used by the marker's accuracy circle and heading cone.
    var userHorizontalAccuracy: CLLocationDistance? {
        locationTracking.userHorizontalAccuracy
    }
    var userCourse: CLLocationDirection? {
        locationTracking.userCourse
    }
    var locationState: LocationState {
        get { locationTracking.locationState }
        set { locationTracking.locationState = newValue }
    }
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
    /// The tram station whose stop-timing card is open, as an index into the
    /// map's `StationIndex.stations`. Tram stations are rail-like badges, not
    /// numbered bus stops, so they need their own selection slot.
    var selectedTramStationIndex: Int?

    /// Dismisses the stop-timing card and clears the selected stop. Called from
    /// the card's Close button and from tapping empty map space.
    func dismissStopCard() {
        selectedStopIndex = nil
        selectedTramStationIndex = nil
    }
    var vehicles: [LiveVehicle] {
        get { realtime.vehicles }
        set { realtime.vehicles = newValue }
    }
    var feedStatus: FeedStatus {
        get { realtime.feedStatus }
        set { realtime.feedStatus = newValue }
    }
    /// The latest ANM realtime snapshot, exposed so the stop timing card can
    /// show live departures without reaching into the coordinator.
    var realtimeSnapshot: ANMRealtimeSnapshot? { realtime.snapshot }
    var lastFeedUpdate: Date?
    var nextArrivalDate: Date? {
        get { realtime.nextArrivalDate }
        set { realtime.nextArrivalDate = newValue }
    }
    var isWaiting: Bool {
        get { trip.isWaiting }
        set { trip.isWaiting = newValue }
    }
    var avatarTired: Bool {
        get { trip.avatarTired }
        set { trip.avatarTired = newValue }
    }
    var isRiding: Bool {
        get { trip.isRiding }
        set { trip.isRiding = newValue }
    }
    var focusVehicleID: String? {
        get { trip.focusVehicleID }
        set { trip.focusVehicleID = newValue }
    }
    var isShowingPicker = false
    var debugDestinationIndex: Int?
    var now = Date()

    // MARK: Directions (owned by DirectionsCoordinator)
    /// A place the user picked from search. It is pinned on the map and shown
    /// as a place card until they ask for directions.
    var searchedPlace: RoutePlace? {
        get { directions.searchedPlace }
        set { directions.searchedPlace = newValue }
    }
    /// The place directions are currently computed for.
    var destinationPlace: RoutePlace? {
        get { directions.destinationPlace }
        set { directions.destinationPlace = newValue }
    }
    var directionsMode: TravelMode {
        get { directions.directionsMode }
        set { directions.directionsMode = newValue }
    }
    var isShowingDirections: Bool {
        get { directions.isShowingDirections }
        set { directions.isShowingDirections = newValue }
    }
    var transitJourneys: [TransitJourney] {
        get { directions.transitJourneys }
        set { directions.transitJourneys = newValue }
    }
    var routePlans: [RoutePlan] {
        get { directions.routePlans }
        set { directions.routePlans = newValue }
    }
    var selectedJourney: TransitJourney? {
        get { directions.selectedJourney }
        set { directions.selectedJourney = newValue }
    }
    var selectedRoutePlan: RoutePlan? {
        get { directions.selectedRoutePlan }
        set { directions.selectedRoutePlan = newValue }
    }
    /// The ride leg currently in focus: driven automatically by `tripProgress`
    /// while a trip is followed, or by a manual tap until the next automatic
    /// phase/leg change wins again.
    var focusedLegID: String? {
        get { directions.focusedLegID }
        set { directions.focusedLegID = newValue }
    }
    /// Current-leg progress for the followed journey, mirrored from
    /// `tripNavigator` for the Live Activity, watch and reminder planner.
    private(set) var tripProgress: TripProgress? {
        get { trip.tripProgress }
        set { trip.tripProgress = newValue }
    }
    /// Full navigation state machine for the active trip: location- and
    /// vehicle-driven phase, real walking steps, off-route and missed-bus
    /// state, and the arrival end state.
    private(set) var tripNavigator: TripNavigator? {
        get { trip.tripNavigator }
        set { trip.tripNavigator = newValue }
    }
    /// The compact navigation card's current and next instruction for this
    /// tick. Pure output of `TripNavigator`.
    private(set) var navigationInstruction: TripNavigationInstruction? {
        get { trip.navigationInstruction }
        set { trip.navigationInstruction = newValue }
    }
    var directionsOverlay: DirectionsOverlay? {
        get { directions.directionsOverlay }
        set { directions.directionsOverlay = newValue }
    }
    var isPlanningDirections: Bool {
        get { directions.isPlanningDirections }
        set { directions.isPlanningDirections = newValue }
    }
    var directionsError: String? {
        get { directions.directionsError }
        set { directions.directionsError = newValue }
    }
    var mapFocusToken = 0
    var lastRouteLoadID: String?
    /// True while MapKit walking geometry for the selected journey is being
    /// resolved. The overlay shows the ride segments and the UI shows a small
    /// progress state instead of a straight-line placeholder.
    var isLoadingWalkingRoutes: Bool {
        get { directions.isLoadingWalkingRoutes }
    }
    var unavailableWalkingLegIDs: Set<String> {
        get { directions.unavailableWalkingLegIDs }
    }
    var resolvedWalkingRoutes: [String: WalkingRoute] {
        get { directions.resolvedWalkingRoutes }
    }
    /// Manual tap focus. Cleared as soon as `TripProgress` changes phase or leg
    /// so automatic changes win again.
    @ObservationIgnored private var manualFocusedLegID: String?
    /// Last automatic progress key whose leg was pushed to the focus fields.
    @ObservationIgnored private var lastAutomaticProgressKey: String?

    private let locationTracking: LocationTrackingCoordinator
    private let watchSession: PhoneWatchSession
    private let trip: TripCoordinator
    private let realtime: RealtimeCoordinator
    private let widgetPublishing: WidgetPublishingCoordinator
    private let savedPlacesCoordinator: SavedPlacesCoordinator
    private let directions: DirectionsCoordinator
    @ObservationIgnored private var lastLocationReplanAt: Date?
    /// Trip reminders are always on for a followed trip; notification
    /// permission is requested only the first time the rider presses Start
    /// trip or I'm waiting, never at launch.

    @ObservationIgnored private var demoBaseDate: Date?
    @ObservationIgnored private var demoBaseWall: Date?
    @ObservationIgnored private var didAutoBoard = false

    init(
        preview: Bool = false,
        recentSearches: RecentSearchesStore? = nil,
        savedPlacesModel: SavedPlacesViewModel? = nil,
        mapControlsModel: MapControlsModel? = nil,
        reminderCenter: TripReminderCenter? = nil,
        realtime: RealtimeCoordinator? = nil,
        widgetPublishing: WidgetPublishingCoordinator? = nil,
        locationTracking: LocationTrackingCoordinator? = nil
    ) {
        let transitStore = TransitStore.shared
        store = transitStore
        let travelHistory = TravelHistory()
        self.history = travelHistory
        let watch = PhoneWatchSession()
        self.watchSession = watch
        self.trip = TripCoordinator(
            reminders: TripReminderScheduler(center: reminderCenter ?? SystemTripReminderCenter()),
            liveActivity: TripLiveActivityController(),
            watchSession: watch
        )
        self.realtime = realtime ?? RealtimeCoordinator()
        self.widgetPublishing = widgetPublishing ?? WidgetPublishingCoordinator()
        let resolvedDirections = DirectionsCoordinator(store: transitStore, history: travelHistory)
        self.directions = resolvedDirections
        let resolvedLocationTracking = locationTracking ?? LocationTrackingCoordinator()
        self.locationTracking = resolvedLocationTracking
        if ProcessInfo.processInfo.environment["DEMO_RESET_SAVED_PLACES"] == "1" {
            // Debug/UI-test harness: start the saved-place flow from empty.
            SavedPlaceStorage.save([], to: SavedPlacesStore.sharedDefaults)
        }
        searchModel = SearchViewModel(store: transitStore, recents: recentSearches)
        let savedModel = savedPlacesModel ?? SavedPlacesViewModel(store: transitStore)
        self.savedPlacesModel = savedModel
        self.savedPlacesCoordinator = SavedPlacesCoordinator(viewModel: savedModel)
        if ProcessInfo.processInfo.environment["DEMO_RESET_MAP_CONTROLS"] == "1" {
            // Debug/UI-test harness: start every test from a flat standard map.
            UserDefaults.standard.removeObject(forKey: StorageKey.mapIs3D)
            UserDefaults.standard.removeObject(forKey: StorageKey.mapStyle)
        }
        self.mapControlsModel = mapControlsModel ?? MapControlsModel()
        savedPlacesCoordinator.onPlaceSelected = { [weak self] place in
            self?.selectPlace(place)
        }
        savedPlacesCoordinator.onSetDestination = { [weak self] place in
            self?.setDestination(place)
        }
        savedPlacesCoordinator.onFocusMap = { [weak self] in
            self?.mapFocusToken += 1
        }
        savedPlacesCoordinator.onOpenSavedPlaces = { [weak self] in
            self?.openSavedPlaces()
        }
        savedPlacesCoordinator.onOpenFollowedTrip = { [weak self] in
            self?.openFollowedTrip() ?? false
        }
        savedModel.onPlacesChanged = { [weak self] places in
            guard let self else { return }
            self.watchSession.publish(savedPlaces: places)
            self.publishWidgetPayload()
        }
        personalisation.onTrainingCompleted = { [weak self] in
            self?.rerankTransitJourneys()
        }

        // Explicit seams into the trip coordinator: the model keeps ownership
        // of journeys, overlays, map focus and widgets.
        trip.currentJourney = { [weak self] in self?.selectedJourney }
        trip.currentLocation = { [weak self] in self?.userCoordinate }
        trip.vehicles = { [weak self] in self?.vehicles ?? [] }
        trip.currentDate = { [weak self] in self?.currentDate() ?? Date() }
        trip.destinationName = { [weak self] journey in
            self?.tripDestinationName(for: journey) ?? "your destination"
        }
        trip.currentRideProgress = { [weak self] in self?.rideProgress }
        trip.liveArrivalForLeg = { [weak self] leg, journey in
            guard let self else { return nil }
            return self.liveArrival(
                for: leg,
                notBefore: self.earliestCatch(for: leg, in: journey),
                walkMinutesBefore: self.walkMinutesBefore(leg, in: journey)
            )
        }
        trip.liveArrivalForJourney = { [weak self] journey in
            self?.liveArrival(forJourney: journey)
        }
        trip.onStartTrip = { [weak self] journey in
            guard let self, let journey else { return }
            self.logDecisionIfNeeded(for: journey, source: .followed)
        }
        trip.applyReplacedJourney = { [weak self] updated, legIndex, newLeg in
            guard let self else { return }
            self.selectedJourney = updated
            if let index = self.transitJourneys.firstIndex(where: { $0.id == updated.id }) {
                self.transitJourneys[index] = updated
            }
            if let index = self.directions.scheduledTransitJourneys
                .firstIndex(where: { $0.id == updated.id }) {
                self.directions.scheduledTransitJourneys[index] = self.directions
                    .scheduledTransitJourneys[index]
                    .replacingRide(at: legIndex, with: newLeg)
            }
            if self.directionsOverlay != nil {
                self.directionsOverlay = self.buildDirectionsOverlay(for: updated)
            }
            self.mapFocusToken += 1
        }
        trip.refreshModel = { [weak self] in self?.refresh() }
        trip.updateRefreshLoop = { [weak self] in self?.updateRefreshLoop() }
        trip.publishWidget = { [weak self] in self?.publishWidgetPayload() }
        trip.beginTripTracking = { [weak self] in self?.locationTracking.beginTripTracking() }
        trip.endTripTracking = { [weak self] in self?.locationTracking.endTripTracking() }
        trip.refreshTracking = { [weak self] in self?.locationTracking.updateTracking() }
        trip.applyWalkingReroute = { [weak self] route, journeyID, legID in
            self?.directions.applyWalkingReroute(route, journeyID: journeyID, legID: legID)
        }
        trip.resetFocusTracking = { [weak self] in
            self?.manualFocusedLegID = nil
            self?.lastAutomaticProgressKey = nil
        }
        trip.resetAutomaticProgressKey = { [weak self] in
            self?.lastAutomaticProgressKey = nil
        }

        // Explicit seams into the directions coordinator: the model keeps
        // ownership of map focus, location, notifications and trip state.
        directions.userCoordinate = { [weak self] in self?.userCoordinate }
        directions.modelNow = { [weak self] in self?.now ?? Date() }
        directions.savedPlaces = { [weak self] in self?.savedPlaces ?? [] }
        directions.decisions = { [weak self] in self?.decisions ?? DecisionLog() }
        directions.scorer = { [weak self] in self?.scorer ?? PreferenceScorer() }
        directions.liveArrival = { [weak self] leg, notBefore in
            self?.liveArrival(for: leg, notBefore: notBefore)
        }
        directions.personalisationPrepareForNewList = { [weak self] in
            self?.personalisation.prepareForNewList()
        }
        directions.isRiding = { [weak self] in self?.isRiding ?? false }
        directions.onJourneyChangedWhileRiding = { [weak self] in
            self?.cancelLeaveNotification()
            self?.trip.endLiveActivity()
        }
        directions.clearManualFocusedLeg = { [weak self] in
            self?.manualFocusedLegID = nil
        }
        directions.clearAutomaticProgressKey = { [weak self] in
            self?.lastAutomaticProgressKey = nil
        }
        directions.resetTripNavigation = { [weak self] in
            self?.tripProgress = nil
            self?.tripNavigator = nil
            self?.navigationInstruction = nil
        }
        directions.applyFocusRouteFields = { [weak self] leg in
            self?.applyFocusRouteFields(to: leg)
        }
        directions.refreshModel = { [weak self] in self?.refresh() }
        directions.scheduleLeaveNotification = { [weak self] in
            self?.scheduleLeaveNotificationIfNeeded()
        }
        directions.focusMap = { [weak self] in self?.mapFocusToken += 1 }
        directions.endTrip = { [weak self] in self?.endTrip() }
        directions.clearTripOffRouteState = { [weak self] in
            self?.clearTripOffRouteState()
        }
        directions.selectPlan = { [weak self] plan, closeSheet in
            self?.selectRoutePlan(plan, closeSheet: closeSheet)
        }
        directions.logDecision = { [weak self] journey, source in
            self?.logDecisionIfNeeded(for: journey, source: source)
        }
        directions.closeSearch = { [weak self] in self?.searchModel.close() }
        directions.setRouteSelection = { [weak self] routeIndex, directionID, stopIndex, destination in
            self?.selectedRouteIndex = routeIndex
            self?.selectedDirectionID = directionID
            self?.selectedStopIndex = stopIndex
            self?.trackedDestinationIndex = destination
            self?.selectedTramStationIndex = nil
        }
        directions.resetRouteSelectionForPlan = { [weak self] in
            self?.selectedRouteIndex = nil
            self?.selectedDirectionID = nil
            self?.selectedStopIndex = nil
            self?.trackedDestinationIndex = nil
            self?.vehicles = []
            self?.nextArrivalDate = nil
            self?.feedStatus = .none
        }
        directions.resetRideState = { [weak self] in self?.resetRideState() }
        directions.hidePicker = { [weak self] in self?.isShowingPicker = false }
        directions.resetRealtimeAttempt = { [weak self] in self?.realtime.resetAttempt() }
        directions.resetRealtimeSelection = { [weak self] in
            self?.realtime.reset()
            self?.feedStatus = .none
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
                savedPlacesCoordinator.seedDemoSavedPlaces(store: store)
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
                let saved = self.savedPlacesCoordinator.watchRoutePlace(for: request)
                self.route(to: saved)
                reply(true)
            }
        }
        watchSession.activate()
        watchSession.publish(savedPlaces: savedPlaces)

        resolvedLocationTracking.hasRouteContext = { [weak self] in
            self?.hasRouteContext ?? false
        }
        resolvedLocationTracking.needsWidgetPublish = { [weak self] in
            self?.widgetPublishing.needsLocationPublish ?? false
        }
        resolvedLocationTracking.onPublishWidget = { [weak self] in
            self?.publishWidgetPayload()
        }
        resolvedLocationTracking.onLocationAccepted = { [weak self] location in
            self?.locationDidChange(location)
        }

        if ProcessInfo.processInfo.environment["SKIP_LOCATION"] == "1" {
            // Debug/testing fallback: stand near Piazza Dante.
            userCoordinate = CLLocationCoordinate2D(latitude: 40.8437, longitude: 14.2527)
            resolvedLocationTracking.userHorizontalAccuracy = 35
            locationState = .demo
        } else {
            resolvedLocationTracking.start()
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
            locationTracking.refreshIdleLocation()
        }
        recenterToken &+= 1
    }

    /// Called by `MapScreen` when the scene phase changes. Leaving the
    /// foreground stops the model clock and realtime polling unless a trip is
    /// being followed; returning refreshes once and takes a fresh coarse fix.
    func setSceneActive(_ active: Bool) {
        guard locationTracking.setSceneActive(active) else { return }
        if active {
            refresh()
        } else {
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

    /// Called after every accepted location fix. The coordinator has already
    /// updated the dot and published the shared location; an open
    /// route/directions/place card refreshes its walking distance (and re-plans
    /// after a meaningful move) while the app is in the foreground.
    private func locationDidChange(_ location: CLLocation) {
        guard locationTracking.isSceneActive else { return }
        if isRiding {
            refresh()
            return
        }
        guard hasRouteContext else { return }
        refresh()
        guard destinationPlace != nil, !isPlanningDirections else { return }
        let reference = directions.lastDirectionsPlanOrigin ?? location.coordinate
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
        directions.resetDirectionResults()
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
        directions.resetDirectionResults()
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
           let generated = directions.transitPlanGeneratedAt,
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
        directions.resetDirectionResults()
        directions.invalidatePendingRequests()
        isShowingDirections = false
        clearSelection()
    }

    // MARK: - Saved places

    /// Drops a pin from a map long-press and asks for an optional name.
    func dropPin(at coordinate: CLLocationCoordinate2D) {
        savedPlacesCoordinator.dropPin(at: coordinate)
    }

    /// Routes to a saved place through the normal destination flow, so saved
    /// stops also use their stable GTFS id after a feed refresh.
    func route(to savedPlace: SavedPlace) {
        savedPlacesCoordinator.route(to: savedPlace, store: store)
    }

    func openSavedPlaces() {
        isShowingPicker = false
        searchModel.close()
        savedPlacesModel.open()
    }

    @discardableResult
    func handleDeepLink(_ url: URL) -> Bool {
        savedPlacesCoordinator.handleDeepLink(url, store: store)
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

    func setDirectionsMode(_ mode: TravelMode) {
        directions.setDirectionsMode(mode)
    }

    func planDirections(preservingJourneyID: String? = nil) {
        directions.planDirections(preservingJourneyID: preservingJourneyID)
    }

    func previewJourney(_ journey: TransitJourney) {
        directions.previewJourney(journey)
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
        directions.walkingLegState(leg)
    }

    func selectJourney(_ journey: TransitJourney) {
        directions.selectJourney(journey)
    }

    // MARK: - Personalisation history

    /// Clears the decision log, learned weights and recent searches. There is
    /// no settings UI any more; kept because the storage/recents tests call it.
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
            context: directions.journeyContext(for: destination, at: now),
            store: store
        )
    }

    func selectRoutePlan(_ plan: RoutePlan, closeSheet: Bool = true) {
        directions.selectRoutePlan(plan, closeSheet: closeSheet)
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
        self.directions.journeyRouteIndex = routeIndex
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
            vehicle: trip.navigationVehicleSnapshot(
                for: journey,
                state: previousState,
                liveETA: etas
            ),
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
                trip.resetFocusVehicleForLegChange()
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
            trip.rerouteWalkingIfNeeded(for: journey)
        }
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

    private func clearTripOffRouteState() {
        guard var state = tripNavigator else { return }
        state.isOffRoute = false
        state.distanceFromWalkRoute = nil
        state.walkProgressMeters = 0
        state.walkStepIndex = 0
        state.distanceToNextTurn = nil
        tripNavigator = state
    }

    /// Builds the overlay for a journey using only resolved walking routes, with
    /// the focused leg highlighted and a fresh revision so the map redraws.
    private func buildDirectionsOverlay(for journey: TransitJourney) -> DirectionsOverlay {
        directions.buildDirectionsOverlay(for: journey)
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

    func rerankTransitJourneys(moveSuggestionToTop: Bool = false) {
        directions.rerankTransitJourneys(moveSuggestionToTop: moveSuggestionToTop)
    }

    func applySelection(
        routeIndex: Int,
        directionID: String,
        stopIndex: Int,
        destinationStopIndex: Int? = nil
    ) {
        directions.applySelection(
            routeIndex: routeIndex,
            directionID: directionID,
            stopIndex: stopIndex,
            destinationStopIndex: destinationStopIndex
        )
    }

    /// Applies a stop chosen from the stop-timing card. A bus card uses the
    /// already tracked line; a tram station card carries its own tram line and
    /// direction, so choosing a different line switches the tracked line to
    /// it first and keeps the card open on the tram station.
    func chooseStopFromTimingCard(
        option: StopTimingOption,
        stationIndex: Int?,
        setDestination: Bool
    ) {
        if selectedRouteIndex != option.routeIndex || selectedDirectionID != option.directionID {
            applySelection(
                routeIndex: option.routeIndex,
                directionID: option.directionID,
                stopIndex: option.stopIndex,
                destinationStopIndex: setDestination ? option.stopIndex : nil
            )
        } else {
            selectedStopIndex = option.stopIndex
            if setDestination {
                trackedDestinationIndex = option.stopIndex
            }
        }
        selectedTramStationIndex = stationIndex
    }

    func clearSelection() {
        directions.clearSelection()
    }

    func openPicker() {
        isShowingPicker = true
    }

    // MARK: - Destination offers

    func rankedOffers(to destinationStopIndex: Int) -> [JourneyOffer] {
        directions.rankedOffers(to: destinationStopIndex)
    }

    func use(offer: JourneyOffer) {
        directions.use(offer: offer)
    }

    // MARK: - Waiting / riding

    func toggleWaiting() {
        trip.toggleWaiting()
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
        trip.startTrip()
    }

    /// Ends the trip immediately. The UI asks for confirmation before calling
    /// this when the rider has not arrived yet.
    func endTrip() {
        trip.endTrip()
    }

    /// Applies the next departure offered after a missed bus: moves the
    /// missed ride leg (and any later legs) onto that trip and resumes waiting.
    func useNextDeparture() {
        trip.useNextDeparture()
    }

    // MARK: - Widget payload

    /// Builds the shared widget payload from the model's current state and
    /// publishes it when the visible content changed (or `force` is set).
    @discardableResult
    func publishWidgetPayload(force: Bool = false) -> Bool {
        let payload = widgetPublishing.makePayload(
            at: currentDate(),
            userCoordinate: userCoordinate,
            savedPlaces: savedPlacesModel.places,
            store: store,
            isRiding: isRiding,
            journey: selectedJourney,
            tripProgress: tripProgress,
            navigation: navigationInstruction,
            destinationName: selectedJourney.map { tripDestinationName(for: $0) } ?? "",
            tripNavigator: tripNavigator
        )
        return widgetPublishing.publish(payload, force: force)
    }

    // MARK: - Local notifications

    private func scheduleLeaveNotificationIfNeeded() {
        trip.scheduleLeaveNotificationIfNeeded()
    }

    private func cancelLeaveNotification() {
        trip.cancelLeaveNotification()
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private func resetRideState() {
        trip.resetRideState()
    }

    // MARK: - Refresh

    func refresh() {
        locationTracking.updateLocationTimeout()
        locationTracking.updateTracking()
        defer { updateRefreshLoop() }

        let current = currentDate()
        now = current
        // Update the current leg before choosing the highlighted route,
        // vehicles and camera frame for this tick.
        advanceTripProgress(at: current)
        defer { trip.refreshLiveActivity(at: current) }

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

        realtime.rebuildVehicles(
            store: store,
            route: route,
            routeIndex: routeIndex,
            direction: direction,
            current: current
        )
        realtime.appendJourneyVehicles(
            store: store,
            journey: selectedJourney,
            isRiding: isRiding,
            focusedLeg: selectedJourney.flatMap(resolvedFocusedLeg(in:))
        )
        trip.syncFocusVehicleWithCurrentLeg()
        realtime.updateNextArrival(
            store: store,
            selectedStopIndex: selectedStopIndex,
            routeIndex: routeIndex,
            direction: direction,
            current: current
        )
        if avatarTired, let nextArrivalDate, nextArrivalDate.timeIntervalSince(current) < 60 {
            avatarTired = false
        }

        if ProcessInfo.processInfo.environment["DEMO_BOARD"] == "1",
           !didAutoBoard,
           !isRiding,
           vehicles.contains(where: { $0.isRealtime }) {
            // Live vehicles arrive asynchronously, so boarding is deferred
            // until the first refresh that actually has a bus to board.
            didAutoBoard = true
            toggleRiding()
        }

        trip.reconcileFocusedVehicle(vehicles: &vehicles, missingTTL: realtime.interval * 3)
    }

    // MARK: - Realtime polling

    private func requestRealtimeIfNeeded() {
        // The coordinator never polls in the background unless a trip is being
        // followed, so an idle backgrounded app does no network or join work.
        realtime.pollIfNeeded(
            now: Date(),
            isSceneActive: locationTracking.isSceneActive,
            isRiding: isRiding,
            rerankKey: { [weak self] snapshot in
                guard let self else { return 0 }
                return self.realtime.rerankSignature(
                    for: snapshot,
                    scheduledJourneys: self.directions.scheduledTransitJourneys,
                    store: self.store,
                    now: self.now
                ) { [self] leg, notBefore, walkMinutes in
                    liveArrival(
                        for: leg,
                        notBefore: notBefore,
                        walkMinutesBefore: walkMinutes,
                        from: snapshot,
                        reference: now
                    )
                }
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

    /// Starts, slows or stops the model clock. There is no timer at all when
    /// the map is idle, which is the primary idle-battery guarantee.
    private func updateRefreshLoop() {
        let cadence = RefreshLoopPolicy.cadence(
            isRiding: isRiding,
            tripArrived: tripProgress?.phase == .arrived,
            isWaiting: isWaiting,
            hasRouteActivity: hasRouteContext,
            isSceneActive: locationTracking.isSceneActive
        )
        realtime.updateRefreshLoop(cadence: cadence) { [weak self] in
            self?.refresh()
        }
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
        self.directions.journeyRouteIndex = routeIndex

        let stopIndices = direction.stopIndices
        let originIndex = stopIndices[stopIndices.count / 5]
        let destinationIndex = stopIndices[(stopIndices.count * 3) / 5]
        if let origin = store.stop(at: originIndex) {
            selectedStopIndex = originIndex
            userCoordinate = origin.coordinate
            locationTracking.userHorizontalAccuracy = 35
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

    private func applyDebugFlags() {
        let environment = ProcessInfo.processInfo.environment

        if let rawOrigin = environment["DEMO_ORIGIN"] {
            let parts = rawOrigin.split(separator: ",")
            if parts.count == 2,
               let latitude = Double(parts[0]),
               let longitude = Double(parts[1]) {
                userCoordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                locationTracking.userHorizontalAccuracy = 35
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

        if let stationName = environment["DEMO_TRAM_STATION"] {
            // Debug/UI-test harness: open the tram timing card for the first
            // tram station matching the query ("1" picks the first one).
            let stationIndex = StationIndex(store: store)
            let match = stationIndex.stations.enumerated().first { _, station in
                guard !TramStationTimingResolver.options(for: station, store: store).isEmpty else {
                    return false
                }
                if stationName == "1" { return true }
                return station.stopIndices.contains { stopIndex in
                    store.stop(at: stopIndex)?.name.localizedCaseInsensitiveContains(stationName) == true
                }
            }
            if let match {
                selectedStopIndex = nil
                selectedTramStationIndex = match.offset
            }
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

        directions.pendingDemoJourneyRoute = environment["DEMO_DIRECTIONS_ROUTE"]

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
