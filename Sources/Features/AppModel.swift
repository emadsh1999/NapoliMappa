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

    var userCoordinate: CLLocationCoordinate2D?
    var locationState: LocationState = .idle
    var recenterToken = 0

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
    /// Current-leg progress for the followed journey. Pure model; updated from
    /// schedule, GPS proximity and live bus ETA.
    private(set) var tripProgress: TripProgress?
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
    private let realtimeClient = ANMRealtimeClient()
    private let liveActivity = TripLiveActivityController()
    private let watchSession = PhoneWatchSession()
    @ObservationIgnored private var realtimeSnapshot: ANMRealtimeSnapshot?
    @ObservationIgnored private var realtimeError = false
    @ObservationIgnored private var isFetchingRealtime = false
    @ObservationIgnored private var lastRealtimeAttempt: Date?
    @ObservationIgnored private var lastFocusVehicle: LiveVehicle?
    @ObservationIgnored private var focusMissingSince: Date?

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshCadence: RefreshCadence = .idle
    @ObservationIgnored private var isSceneActive = true
    @ObservationIgnored private var lastLiveActivityState: TripActivityAttributes.ContentState?
    @ObservationIgnored private var lastLiveActivityUpdate: Date?
    @ObservationIgnored private var realtimeRerankKey: Int?
    @ObservationIgnored private var waitingTask: Task<Void, Never>?
    @ObservationIgnored private var directionsTask: Task<Void, Never>?
    @ObservationIgnored private var locationRequestedAt: Date?

    @ObservationIgnored private var notificationsAuthorized = false
    private let reminders: TripReminderScheduler
    /// Settings > Notifications. Defaults to on, but permission is only
    /// requested the first time the rider explicitly follows a trip.
    private(set) var tripRemindersEnabled = true

    @ObservationIgnored private var demoBaseDate: Date?
    @ObservationIgnored private var demoBaseWall: Date?
    @ObservationIgnored private var didAutoBoard = false

    private let tiredAfter: TimeInterval = 8
    private let realtimeInterval: TimeInterval = 15

    init(
        preview: Bool = false,
        recentSearches: RecentSearchesStore? = nil,
        savedPlacesModel: SavedPlacesViewModel? = nil,
        mapControlsModel: MapControlsModel? = nil,
        reminderCenter: TripReminderCenter? = nil
    ) {
        let transitStore = TransitStore.shared
        store = transitStore
        self.reminders = TripReminderScheduler(center: reminderCenter ?? SystemTripReminderCenter())
        if let saved = UserDefaults.standard.object(forKey: StorageKey.tripRemindersEnabled) as? Bool {
            self.tripRemindersEnabled = saved
        }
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
            WidgetCenter.shared.reloadTimelines(ofKind: SharedLocationStore.widgetKind)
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
                self.userCoordinate = location.coordinate
                self.locationState = .live
                if SharedLocationStore.record(location) {
                    WidgetCenter.shared.reloadTimelines(ofKind: SharedLocationStore.widgetKind)
                }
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
    }

    // MARK: - Location

    var hasLocationFix: Bool {
        locationState == .live || locationState == .demo
    }

    func recenterOnUser() {
        guard userCoordinate != nil else { return }
        locationProvider.refreshIdleLocation()
        recenterToken &+= 1
    }

    /// Called by `MapScreen` when the scene phase changes. Leaving the
    /// foreground stops the model clock and realtime polling unless a trip is
    /// being followed; returning refreshes once and takes a fresh coarse fix.
    func setSceneActive(_ active: Bool) {
        guard isSceneActive != active else { return }
        isSceneActive = active
        if active {
            locationProvider.refreshIdleLocation()
            refresh()
        } else {
            updateRefreshLoop()
        }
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
            planDirections()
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
            cancelLeaveNotification()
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

    func planDirections() {
        guard let destination = destinationPlace else { return }

        directionsTask?.cancel()
        let requestID = requestGate.begin()
        directionsError = nil
        isPlanningDirections = true
        let origin = userCoordinate ?? JourneyPlanner.naplesCenter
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
                self.transitJourneys = journeys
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

                if let chosen = preferred ?? self.transitJourneys.first {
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
            // A journey change cancels every reminder for the old itinerary
            // before the new leg set is scheduled.
            cancelLeaveNotification()
        }
        selectedJourney = journey
        selectedRoutePlan = nil
        routePlans = []
        manualFocusedLegID = nil
        focusedLegID = journey.rideLegs.first?.id
        resolvedWalkingRoutes = [:]
        unavailableWalkingLegIDs = []
        isLoadingWalkingRoutes = false
        // Following a newly chosen option restarts progress at its first leg.
        if isRiding {
            tripProgress = nil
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
        previewJourney(journey)
        logDecisionIfNeeded(for: journey, source: .selected)
        // Keep the directions sheet open: the selected option expands into a
        // step-by-step itinerary, exactly like a normal map app. The itinerary
        // has a "Show on map" action when the rider wants the full map.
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
        tripRemindersEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: StorageKey.tripRemindersEnabled)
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
        lastRealtimeAttempt = nil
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

    /// Advances `tripProgress` for the followed journey and pushes automatic
    /// phase/leg changes into the focus fields. A manual tap survives while the
    /// progress key is unchanged; the next automatic change clears it.
    private func advanceTripProgress(at current: Date) {
        guard isRiding, let journey = selectedJourney else {
            if tripProgress != nil { tripProgress = nil }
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

        let previousRideIndex = tripProgress?.rideIndex
        let progress = TripProgress.advance(
            previous: tripProgress,
            journey: journey,
            store: store,
            now: current,
            location: userCoordinate,
            liveETA: etas
        )
        tripProgress = progress
        guard let progress,
              journey.rideLegs.indices.contains(progress.rideIndex) else { return }
        let leg = journey.rideLegs[progress.rideIndex]
        let automaticKey = "\(progress.rideIndex)-\(progress.phase.rawValue)"

        let automaticChanged = lastAutomaticProgressKey != automaticKey
        if automaticChanged {
            // Automatic phase/leg changes beat manual tap focus.
            lastAutomaticProgressKey = automaticKey
            manualFocusedLegID = nil
            focusedLegID = leg.id
            if previousRideIndex != progress.rideIndex {
                // A followed vehicle from the previous leg is no longer the
                // rider's bus; do not let its disappearance stop the trip.
                focusVehicleID = nil
                lastFocusVehicle = nil
                focusMissingSince = nil
            }
            applyFocusRouteFields(to: leg)
            if let journey = selectedJourney, directionsOverlay != nil {
                directionsOverlay = buildDirectionsOverlay(for: journey)
            }
            mapFocusToken += 1
            // The set of upcoming legs changed: replace the per-leg reminders.
            scheduleLeaveNotificationIfNeeded()
        } else if manualFocusedLegID == nil, focusedLegID != leg.id {
            // e.g. journey was replaced/refined with the same progress key.
            applyFocus(to: leg, moveCamera: true, refreshNow: false)
        }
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
            from: realtimeSnapshot,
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
        guard let leg, leg.kind == .ride,
              let routeIndex = leg.routeIndex,
              let direction = leg.direction,
              let boardingStopIndex = leg.boardingStopIndex else { return nil }
        let lowerBound = notBefore ?? now
        // Only claim a live bus the rider could actually board. A feed entry
        // hours after the scheduled departure belongs to a different run.
        let deadline = lowerBound.addingTimeInterval(45 * 60)
        return liveArrivals(
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            from: snapshot,
            reference: reference
        ).first { arrival in
            arrival.expected >= lowerBound.addingTimeInterval(-30)
                && arrival.expected <= deadline
        }?.withLeaveIn(walkMinutes: walkMinutesBefore)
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
    /// The shortest current travel time is still always offered first.
    func rerankTransitJourneys() {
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
        transitJourneys = ranked

        if let selected = selectedJourney,
           let updated = ranked.first(where: { $0.id == selected.id }) {
            selectedJourney = updated
        }
    }

    func liveArrivals(
        routeIndex: Int,
        direction: Int,
        boardingStopIndex: Int
    ) -> [LiveBusArrival] {
        liveArrivals(
            routeIndex: routeIndex,
            direction: direction,
            boardingStopIndex: boardingStopIndex,
            from: realtimeSnapshot,
            reference: Date()
        )
    }

    private func liveArrivals(
        routeIndex: Int,
        direction: Int,
        boardingStopIndex: Int,
        from snapshot: ANMRealtimeSnapshot?,
        reference: Date
    ) -> [LiveBusArrival] {
        guard let route = store.route(at: routeIndex),
              LiveCapability.supports(route),
              let snapshot,
              let boardingStop = store.stop(at: boardingStopIndex) else { return [] }

        let externalRouteID = route.id.hasPrefix("ANM:") ? String(route.id.dropFirst(4)) : route.id
        let feedStopID = boardingStop.id.hasPrefix("ANM:") ? String(boardingStop.id.dropFirst(4)) : boardingStop.id

        var result: [LiveBusArrival] = []
        for vehicle in snapshot.vehicles where vehicle.routeID == externalRouteID {
            if let vehicleDirection = vehicle.direction, vehicleDirection != direction { continue }
            guard let tripID = vehicle.tripID,
                  let trip = store.trip(externalID: tripID),
                  let boardingPosition = trip.stops.firstIndex(where: { $0.stopIndex == boardingStopIndex }) else { continue }

            // Drop buses that have already left the boarding stop.
            if let currentStopID = vehicle.currentStopID,
               let currentPosition = trip.stops.firstIndex(where: { stopID(for: $0.stopIndex) == currentStopID }),
               currentPosition > boardingPosition {
                continue
            }

            let scheduled = TransitClock.date(
                secondsSinceMidnight: trip.stops[boardingPosition].arrival,
                on: reference
            )

            // Trip updates can be minutes behind the vehicle feed, and their
            // absolute times may already be in the past. The measured stop
            // sequence is the freshest delay signal; trip updates are only a
            // fallback.
            let measuredDelay: TimeInterval = {
                if let sequence = vehicle.currentStopSequence,
                   sequence >= 1,
                   sequence <= trip.stops.count {
                    let current = TransitClock.date(
                        secondsSinceMidnight: trip.stops[sequence - 1].arrival,
                        on: reference
                    )
                    return reference.timeIntervalSince(current)
                }
                if let update = snapshot.stopUpdates[tripID]?[feedStopID] {
                    if let time = update.time {
                        return time.timeIntervalSince(scheduled)
                    }
                    if let delay = update.delay {
                        return TimeInterval(delay)
                    }
                }
                return 0
            }()

            // Ignore absurd measurements (wrong service day, parked bus, …).
            let delay = min(max(measuredDelay, -300), 2_700)
            let expected = scheduled.addingTimeInterval(delay)

            guard expected.timeIntervalSince(reference) > -120 else { continue }
            let minutes = max(0, Int((expected.timeIntervalSince(reference) / 60).rounded()))
            // current_stop_sequence is 1-based and identifies the stop the
            // vehicle is working towards. The gap to the boarding stop is how
            // many stops the rider still has to watch the bus pass.
            let stopsAway: Int? = {
                guard let sequence = vehicle.currentStopSequence, sequence >= 1 else { return nil }
                return max(0, boardingPosition - (sequence - 1))
            }()
            result.append(LiveBusArrival(
                id: "live-\(vehicle.id)",
                vehicleID: vehicle.id,
                vehicleLabel: vehicle.label,
                expected: expected,
                minutes: minutes,
                routeShortName: route.shortName,
                boardingStopName: boardingStop.name,
                isRealtime: true,
                stopsAway: stopsAway,
                leaveInMinutes: nil
            ))
        }

        return result.sorted { $0.expected < $1.expected }
    }

    private func stopID(for stopIndex: Int) -> String? {
        guard let stop = store.stop(at: stopIndex) else { return nil }
        return stop.id.hasPrefix("ANM:") ? String(stop.id.dropFirst(4)) : stop.id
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
        transitJourneys = ranked
        if let selected = selectedJourney,
           let updated = ranked.first(where: { $0.id == selected.id }) {
            selectedJourney = updated
        }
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
        lastRealtimeAttempt = nil
        refresh()
    }

    func clearSelection() {
        selectedRouteIndex = nil
        selectedDirectionID = nil
        selectedStopIndex = nil
        trackedDestinationIndex = nil
        focusedLegID = nil
        realtimeSnapshot = nil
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
            isRiding = false
            focusVehicleID = nil
            lastFocusVehicle = nil
            focusMissingSince = nil
            cancelLeaveNotification()
            stopRideTracking()
            updateRefreshLoop()
            return
        }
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
        isWaiting = false
        avatarTired = false
        waitingTask?.cancel()
        waitingTask = nil

        // Start (or restart) current-leg progress at this moment and push the
        // automatic current leg into focus before building the activity.
        manualFocusedLegID = nil
        tripProgress = nil
        lastAutomaticProgressKey = nil
        advanceTripProgress(at: currentDate())

        // Permission is requested only when the rider actually starts
        // following a bus, not at launch.
        requestNotificationPermissionIfNeeded()
        scheduleLeaveNotificationIfNeeded()
        startRideTracking()
        updateRefreshLoop()
    }

    // MARK: - Live Activity

    private func startRideTracking() {
        locationProvider.beginTripTracking()
        refreshLiveActivity(at: currentDate())
    }

    private func stopRideTracking() {
        tripProgress = nil
        lastAutomaticProgressKey = nil
        manualFocusedLegID = nil
        cancelLeaveNotification()
        liveActivity.end()
        lastLiveActivityState = nil
        lastLiveActivityUpdate = nil
        watchSession.publish(trip: nil)
        locationProvider.endTripTracking()
    }

    /// Called after every refresh and when riding starts. The activity follows
    /// the `TripProgress` current leg for every mode; scheduled rail/metro/tram/
    /// funicular/EAV services get a “scheduled” card instead of live data.
    private func refreshLiveActivity(at current: Date) {
        guard let trip = tripActivity(at: current) else {
            let wasShowingTrip = lastLiveActivityState != nil
            liveActivity.end()
            lastLiveActivityState = nil
            lastLiveActivityUpdate = nil
            if wasShowingTrip {
                watchSession.publish(trip: nil)
            }
            return
        }

        if liveActivity.isActive {
            // ActivityKit updates are expensive and rate-limited. Update on a
            // meaningful state change, otherwise at most every 15 seconds.
            let changed = TripActivityChange.isMeaningful(
                from: lastLiveActivityState,
                to: trip.state
            )
            let elapsed = lastLiveActivityUpdate.map { current.timeIntervalSince($0) } ?? .infinity
            guard changed || elapsed >= 15 else { return }
            liveActivity.update(state: trip.state, staleDate: trip.staleDate)
        } else {
            liveActivity.start(
                attributes: trip.attributes,
                state: trip.state,
                staleDate: trip.staleDate
            )
        }
        lastLiveActivityState = trip.state
        lastLiveActivityUpdate = current
        watchSession.publish(trip: WatchTripSnapshot(
            journeyID: trip.attributes.journeyID,
            state: trip.state
        ))
        if trip.state.phase == .arrived {
            // Keep the arrival card visible but stop using background location.
            locationProvider.endTripTracking()
        }
    }

    /// Builds the one payload both the Live Activity and the watch render from
    /// the current `TripProgress` leg. Any ride mode is allowed; only a current
    /// ANM surface bus can supply live ETA/stops-away data.
    private func tripActivity(
        at current: Date
    ) -> (attributes: TripActivityAttributes, state: TripActivityAttributes.ContentState, staleDate: Date)? {
        guard isRiding,
              let journey = selectedJourney,
              let progress = tripProgress,
              let ride = TripActivityBuilder.currentRide(for: journey, progress: progress) else {
            return nil
        }
        let lastAlightingName = journey.rideLegs.last?
            .alightingStopIndex
            .flatMap { store.stop(at: $0)?.name }
        let destinationName = destinationPlace?.name
            ?? lastAlightingName
            ?? "your destination"
        let live = liveArrival(
            for: ride,
            notBefore: earliestCatch(for: ride, in: journey),
            walkMinutesBefore: walkMinutesBefore(ride, in: journey)
        )
        guard let attributes = TripActivityBuilder.attributes(
            for: journey,
            store: store,
            originName: "Your location",
            destinationName: destinationName
        ),
        let state = TripActivityBuilder.state(
            for: journey,
            progress: progress,
            store: store,
            live: live,
            stopsRemaining: rideProgress?.stopsRemaining,
            destinationName: destinationName,
            at: current
        ) else { return nil }

        return (
            attributes,
            state,
            TripActivityBuilder.staleDate(for: journey, now: current)
        )
    }

    // MARK: - Local notifications

    private func requestNotificationPermissionIfNeeded() {
        guard tripRemindersEnabled else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let granted = await self.reminders.requestAuthorization()
            guard !Task.isCancelled else { return }
            self.notificationsAuthorized = granted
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
        guard isRiding, tripRemindersEnabled, notificationsAuthorized,
              let journey = selectedJourney else {
            cancelLeaveNotification()
            return
        }
        // Arriving at the destination is trip end: drop both pending and
        // already-delivered reminders for this trip.
        if tripProgress?.phase == .arrived {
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

        let plans = TripNotificationPlanner.plans(
            for: journey,
            progress: tripProgress,
            store: store,
            liveETA: etas,
            now: current
        )
        reminders.reconcile(plans: plans, now: current)
    }

    private func cancelLeaveNotification() {
        reminders.cancelAll()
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
        cancelLeaveNotification()
        stopRideTracking()
    }

    // MARK: - Refresh

    func refresh() {
        updateLocationTimeout()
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
                   Date().timeIntervalSince(since) > realtimeInterval * 3 {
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

        if LiveCapability.supports(route), let snapshot = realtimeSnapshot {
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
        } else if isFetchingRealtime && realtimeSnapshot == nil {
            feedStatus = .connecting
        } else if realtimeError {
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
              let snapshot = realtimeSnapshot else { return }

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
        let scheduled = TransitClock.date(secondsSinceMidnight: scheduledSeconds, on: current)
        guard let snapshot = realtimeSnapshot,
              !trip.externalID.isEmpty,
              let stop = store.stop(at: stopIndex),
              stop.id.hasPrefix("ANM:"),
              let updates = snapshot.stopUpdates[trip.externalID] else {
            return scheduled
        }

        let feedStopID = String(stop.id.dropFirst(4))
        guard let update = updates[feedStopID] else { return scheduled }
        if let time = update.time {
            return time
        }
        if let delay = update.delay {
            return scheduled.addingTimeInterval(TimeInterval(delay))
        }
        return scheduled
    }

    // MARK: - Realtime polling

    private func requestRealtimeIfNeeded() {
        // Never poll in the background unless a trip is being followed; an
        // idle backgrounded app should do no network or join work.
        guard isSceneActive || isRiding else { return }
        let wall = Date()
        guard !isFetchingRealtime else { return }
        if let last = lastRealtimeAttempt, wall.timeIntervalSince(last) < realtimeInterval { return }

        lastRealtimeAttempt = wall
        isFetchingRealtime = true
        if realtimeSnapshot == nil && feedStatus == .none {
            feedStatus = .connecting
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                let snapshot = try await self.realtimeClient.fetch()
                let previousKey = self.realtimeRerankKey
                self.realtimeSnapshot = snapshot
                self.realtimeError = false
                self.lastFeedUpdate = snapshot.fetchedAt
                #if DEBUG
                // Joining GTFS-RT trips to the bundle is CPU work and does
                // not belong on the main actor at 15-second cadence.
                let store = self.store
                Task.detached(priority: .utility) {
                    ANMRealtimeClient.logJoinStats(snapshot: snapshot, store: store)
                }
                #endif
                let newKey = self.realtimeRerankKey(for: snapshot)
                self.realtimeRerankKey = newKey
                // Re-rank only when a live ETA that affects the list moved by
                // at least 30 s; a new poll id with the same prediction is a
                // no-op for the planner.
                if newKey != previousKey {
                    self.rerankTransitJourneys()
                }
                self.scheduleLeaveNotificationIfNeeded()
            } catch {
                self.realtimeError = true
            }
            self.isFetchingRealtime = false
            self.refresh()
        }
    }

    /// Cheap signature of the live ETAs that actually affect re-ranking
    /// (single-ride bus journeys). Expected times are bucketed to 30 seconds.
    private func realtimeRerankKey(for snapshot: ANMRealtimeSnapshot?) -> Int {
        guard let snapshot else { return 0 }
        var hasher = Hasher()
        for journey in scheduledTransitJourneys {
            guard journey.rideLegs.count == 1,
                  let ride = journey.rideLegs.first,
                  let routeIndex = ride.routeIndex,
                  let route = store.route(at: routeIndex),
                  LiveCapability.supports(route),
                  let scheduledDeparture = ride.departure else {
                hasher.combine(journey.id)
                continue
            }
            let walkMinutes = journey.legs.first?.minutes ?? 0
            let walkReady = now.addingTimeInterval(TimeInterval(walkMinutes * 60))
            let earliest = max(walkReady, scheduledDeparture.addingTimeInterval(-600))
            let arrival = liveArrival(
                for: ride,
                notBefore: earliest,
                walkMinutesBefore: walkMinutes,
                from: snapshot,
                reference: now
            )
            hasher.combine(journey.id)
            if let arrival {
                let bucket = Int((arrival.expected.timeIntervalSince1970 / 30).rounded())
                hasher.combine(bucket)
                hasher.combine(arrival.id)
            } else {
                hasher.combine(0)
            }
        }
        return hasher.finalize()
    }

    /// Starts, slows or stops the model clock. There is no timer at all when
    /// the map is idle, which is the primary idle-battery guarantee.
    private func updateRefreshLoop() {
        let cadence = RefreshLoopPolicy.cadence(
            isRiding: isRiding,
            tripArrived: tripProgress?.phase == .arrived,
            isWaiting: isWaiting,
            hasRouteActivity: selectedRouteIndex != nil
                || selectedJourney != nil
                || directionsOverlay != nil
                || isShowingDirections,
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
