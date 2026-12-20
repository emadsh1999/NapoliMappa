import Foundation
import Observation
import CoreLocation

/// Owns journey planning, walking-route refinement, live re-ranking and the
/// directions overlay. Observable journey/directions state lives here and is
/// forwarded by `AppModel`; cross-model actions are explicit closures.
@MainActor
@Observable
final class DirectionsCoordinator {
    @ObservationIgnored let store: TransitStore
    @ObservationIgnored let history: TravelHistory
    @ObservationIgnored private let requestGate = LatestRequestGate()
    @ObservationIgnored private var walkingRefinementToken = UUID()
    @ObservationIgnored private var overlayRevision = 0
    @ObservationIgnored var directionsTask: Task<Void, Never>?
    @ObservationIgnored var lastDirectionsPlanOrigin: CLLocationCoordinate2D?
    /// Real MapKit routes already resolved per journey, keyed by journey id and
    /// leg id. Re-ranking and re-previewing reuse these instead of falling back
    /// to the planner's straight-line estimates.
    @ObservationIgnored private var walkingRouteCache: [String: [String: WalkingRoute]] = [:]

    var searchedPlace: RoutePlace?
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
    var directionsOverlay: DirectionsOverlay?
    var isPlanningDirections = false
    var directionsError: String?
    /// True while MapKit walking geometry for the selected journey is being
    /// resolved. The overlay shows the ride segments and the UI shows a small
    /// progress state instead of a straight-line placeholder.
    private(set) var isLoadingWalkingRoutes = false
    private(set) var unavailableWalkingLegIDs: Set<String> = []
    private(set) var resolvedWalkingRoutes: [String: WalkingRoute] = [:]

    @ObservationIgnored var journeyRouteIndex: Int?
    @ObservationIgnored var scheduledTransitJourneys: [TransitJourney] = []
    @ObservationIgnored var transitPlanGeneratedAt: Date?
    @ObservationIgnored var pendingDemoJourneyRoute: String?

    // Explicit model seams wired once by `AppModel`.
    @ObservationIgnored var userCoordinate: () -> CLLocationCoordinate2D? = { nil }
    @ObservationIgnored var modelNow: () -> Date = { Date() }
    @ObservationIgnored var savedPlaces: () -> [SavedPlace] = { [] }
    @ObservationIgnored var decisions: () -> DecisionLog = { DecisionLog() }
    @ObservationIgnored var scorer: () -> PreferenceScorer = { PreferenceScorer() }
    @ObservationIgnored var liveArrival: (TransitJourneyLeg, Date?) -> LiveBusArrival? = { _, _ in nil }
    @ObservationIgnored var personalisationPrepareForNewList: () -> Void = {}
    @ObservationIgnored var isRiding: () -> Bool = { false }
    @ObservationIgnored var onJourneyChangedWhileRiding: () -> Void = {}
    @ObservationIgnored var clearManualFocusedLeg: () -> Void = {}
    @ObservationIgnored var clearAutomaticProgressKey: () -> Void = {}
    @ObservationIgnored var resetTripNavigation: () -> Void = {}
    @ObservationIgnored var applyFocusRouteFields: (TransitJourneyLeg?) -> Void = { _ in }
    @ObservationIgnored var refreshModel: () -> Void = {}
    @ObservationIgnored var scheduleLeaveNotification: () -> Void = {}
    @ObservationIgnored var focusMap: () -> Void = {}
    @ObservationIgnored var endTrip: () -> Void = {}
    @ObservationIgnored var clearTripOffRouteState: () -> Void = {}
    @ObservationIgnored var selectPlan: (RoutePlan, Bool) -> Void = { _, _ in }
    @ObservationIgnored var logDecision: (TransitJourney, DecisionSource) -> Void = { _, _ in }
    @ObservationIgnored var closeSearch: () -> Void = {}
    @ObservationIgnored var setRouteSelection: (Int?, String?, Int?, Int?) -> Void = { _, _, _, _ in }
    @ObservationIgnored var resetRouteSelectionForPlan: () -> Void = {}
    @ObservationIgnored var resetRideState: () -> Void = {}
    @ObservationIgnored var hidePicker: () -> Void = {}
    @ObservationIgnored var resetRealtimeAttempt: () -> Void = {}
    @ObservationIgnored var resetRealtimeSelection: () -> Void = {}

    init(store: TransitStore = .shared, history: TravelHistory = TravelHistory()) {
        self.store = store
        self.history = history
    }

    deinit {
        directionsTask?.cancel()
    }

    func invalidatePendingRequests() {
        _ = requestGate.begin()
    }

    // MARK: - Planning

    func resetDirectionResults() {
        if isRiding(), selectedJourney != nil {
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
        resetTripNavigation()
        clearManualFocusedLeg()
        clearAutomaticProgressKey()
        cancelWalkingRefinement(clearCache: true)
    }

    /// Invalidates an in-flight MapKit walking lookup so a late response can
    /// never overwrite a newer journey's overlay.
    func cancelWalkingRefinement(clearCache: Bool) {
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
        let origin = userCoordinate() ?? JourneyPlanner.naplesCenter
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
                let decisions = self.decisions()
                let savedPlaces = self.savedPlaces()
                let scorer = self.scorer()
                let planNow = self.modelNow()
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
                self.transitPlanGeneratedAt = self.modelNow()
                // Start empty so the first rerank installs the suggestion
                // order (top suggestion first, all other options after it).
                self.transitJourneys = []
                self.routePlans = []
                self.selectedRoutePlan = nil
                self.personalisationPrepareForNewList()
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
                    self.selectPlan(plan, false)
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
        let riding = isRiding()
        if riding, journeyChanged {
            // A journey change cancels every reminder and the Live Activity
            // for the old itinerary before the new leg set is scheduled.
            onJourneyChangedWhileRiding()
        }
        selectedJourney = journey
        selectedRoutePlan = nil
        routePlans = []
        clearManualFocusedLeg()
        focusedLegID = journey.rideLegs.first?.id
        resolvedWalkingRoutes = [:]
        unavailableWalkingLegIDs = []
        isLoadingWalkingRoutes = false
        // A newly chosen option restarts navigation at its first leg.
        if riding {
            resetTripNavigation()
            clearAutomaticProgressKey()
        }
        // Until MapKit returns, draw only the ride segments. The planner's
        // straight-line walk estimates never reach the map.
        directionsOverlay = buildDirectionsOverlay(for: journey)
        applyFocusRouteFields(journey.rideLegs.first)

        refreshModel()
        if riding, journeyChanged {
            scheduleLeaveNotification()
        }
        focusMap()
        refineWalkingRoutes(for: journey)
    }

    func walkingLegState(_ leg: TransitJourneyLeg) -> AppModel.WalkingLegDisplayState {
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
        let start = CLLocation(latitude: first.latitude, longitude: first.longitude)
        let end = CLLocation(latitude: last.latitude, longitude: last.longitude)
        return start.distance(from: end) >= 20
    }

    func selectJourney(_ journey: TransitJourney) {
        // Tapping the already-selected option keeps it open and highlighted.
        guard selectedJourney?.id != journey.id else { return }
        previewJourney(journey)
        logDecision(journey, .selected)
        // Keep the directions sheet open and every other option visible: the
        // selected option expands into a step-by-step itinerary, exactly like a
        // normal map app. "Show on map" is available when the rider wants the
        // full map.
    }

    func selectRoutePlan(_ plan: RoutePlan, closeSheet: Bool = true) {
        selectedRoutePlan = plan
        selectedJourney = nil
        focusedLegID = nil
        transitJourneys = []
        resetRouteSelectionForPlan()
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
        focusMap()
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
        closeSearch()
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

        setRouteSelection(routeIndex, directionID, stopIndex, destinationStopIndex)
        resetRideState()
        hidePicker()
        resetRealtimeAttempt()
        refreshModel()
    }

    func clearSelection() {
        setRouteSelection(nil, nil, nil, nil)
        directionsOverlay = nil
        focusedLegID = nil
        resetRealtimeSelection()
        cancelWalkingRefinement(clearCache: true)
        resetRideState()
        hidePicker()
        refreshModel()
    }

    // MARK: - Overlay and walking routes

    func applyWalkingReroute(_ route: WalkingRoute, journeyID: String, legID: String) {
        guard isRiding(),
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
        clearTripOffRouteState()
        if directionsOverlay != nil {
            directionsOverlay = buildDirectionsOverlay(for: updated)
        }
        rerankAfterWalkingRefinement()
        refreshModel()
        scheduleLeaveNotification()
    }

    /// Builds the overlay for a journey using only resolved walking routes, with
    /// the focused leg highlighted and a fresh revision so the map redraws.
    func buildDirectionsOverlay(for journey: TransitJourney) -> DirectionsOverlay {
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

    // MARK: - Ranking

    /// The one context shared by ranking and decision logging. It only stores
    /// coarse cells; the exact coordinate is used transiently to measure
    /// walking access and then discarded.
    func journeyContext(for destination: RoutePlace, at date: Date) -> JourneyContext {
        let origin = userCoordinate() ?? JourneyPlanner.naplesCenter
        return JourneyContext.make(
            now: date,
            origin: origin,
            destination: destination.coordinate,
            originCell: userCoordinate().map(JourneyCell.init) ?? .unknown,
            destinationCell: JourneyCell(coordinate: destination.coordinate),
            store: store,
            savedPlaces: savedPlaces(),
            decisions: decisions()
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

        let now = modelNow()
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
            guard let live = liveArrival(ride, earliest) else { return journey }
            let shift = live.expected.timeIntervalSince(scheduledDeparture)
            guard abs(shift) > 30 else { return journey }
            return journey.shifted(by: shift)
        }

        let context = journeyContext(for: destination, at: now)
        let ranked = TransitJourneyPlanner.rank(
            adjusted,
            store: store,
            context: context,
            decisions: decisions(),
            scorer: scorer()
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
            decisions: decisions(),
            scorer: scorer()
        )
        // Walking refinements update prices in place; the chosen row keeps
        // its position and stays highlighted while its itinerary changes.
        applyRerankedOptions(ranked, moveSuggestionToTop: false)
    }

    // MARK: - Destination offers

    func rankedOffers(to destinationStopIndex: Int) -> [JourneyOffer] {
        let now = modelNow()
        var offers = JourneyPlanner.directOffers(
            store: store,
            from: userCoordinate(),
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
            offers[index].score = scorer().score(features)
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
}
