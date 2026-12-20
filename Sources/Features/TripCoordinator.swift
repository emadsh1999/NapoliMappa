import Foundation
import Observation
import CoreLocation

/// The exact Live Activity payload built by the app and consumed by the
/// coordinator. Keeping it a value lets tests exercise throttling without
/// ActivityKit.
struct TripActivityPayload {
    let attributes: TripActivityAttributes
    let state: TripActivityAttributes.ContentState
    let staleDate: Date
}

/// Narrow seam over ActivityKit so the coordinator can be tested with a fake.
@MainActor
protocol TripLiveActivitySink: AnyObject {
    var isActive: Bool { get }
    func start(
        attributes: TripActivityAttributes,
        state: TripActivityAttributes.ContentState,
        staleDate: Date
    )
    func update(state: TripActivityAttributes.ContentState, staleDate: Date)
    /// Ends the activity with its final arrived state and a timed dismissal
    /// so the arrival card stays glanceable briefly, then disappears.
    func finish(
        state: TripActivityAttributes.ContentState,
        staleDate: Date,
        dismissAt: Date
    )
    func end()
}

extension TripLiveActivityController: TripLiveActivitySink {}

/// ActivityKit updates are expensive and rate-limited: a meaningful phase/ETA
/// change may update immediately, otherwise at most once every 15 seconds.
enum LiveActivityUpdatePolicy {
    static let minimumInterval: TimeInterval = 15

    static func shouldUpdate(
        previous: TripActivityAttributes.ContentState?,
        lastUpdate: Date?,
        current: Date,
        new: TripActivityAttributes.ContentState,
        minimumInterval: TimeInterval = minimumInterval
    ) -> Bool {
        guard let previous else { return true }
        if TripActivityChange.isMeaningful(from: previous, to: new) {
            return true
        }
        let elapsed = lastUpdate.map { current.timeIntervalSince($0) } ?? .infinity
        return elapsed >= minimumInterval
    }
}

/// Owns the trip-following side effects that are independent of map state:
/// quiet per-leg reminders, the Live Activity lifecycle and the watch trip
/// snapshot. `AppModel` still decides what a trip is and builds the payloads.
@MainActor
@Observable
final class TripCoordinator {
    @ObservationIgnored private let reminders: TripReminderScheduler
    @ObservationIgnored private let liveActivity: TripLiveActivitySink
    @ObservationIgnored private let watchSession: PhoneWatchSession
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: TransitStore

    private(set) var notificationsAuthorized = false
    private(set) var remindersEnabled: Bool
    @ObservationIgnored private(set) var lastLiveActivityState: TripActivityAttributes.ContentState?
    @ObservationIgnored private var lastLiveActivityUpdate: Date?

    // Observable trip state forwarded by `AppModel` so SwiftUI observation
    // keeps working without exposing the coordinator.
    var isWaiting = false
    var avatarTired = false
    var isRiding = false
    var focusVehicleID: String?
    var tripProgress: TripProgress?
    var tripNavigator: TripNavigator?
    var navigationInstruction: TripNavigationInstruction?

    @ObservationIgnored private var waitingTask: Task<Void, Never>?
    @ObservationIgnored private var walkingRerouteTask: Task<Void, Never>?
    @ObservationIgnored private var lastWalkingRerouteAt: Date?
    @ObservationIgnored private var lastFocusVehicle: LiveVehicle?
    @ObservationIgnored private var focusMissingSince: Date?
    @ObservationIgnored private var rideStartedWall: Date?
    private let tiredAfter: TimeInterval = 8

    // Explicit model seams wired once by `AppModel`. No coordinator keeps a
    // strong reference back to the model.
    @ObservationIgnored var currentJourney: () -> TransitJourney? = { nil }
    @ObservationIgnored var currentLocation: () -> CLLocationCoordinate2D? = { nil }
    @ObservationIgnored var vehicles: () -> [LiveVehicle] = { [] }
    @ObservationIgnored var currentDate: () -> Date = { Date() }
    @ObservationIgnored var destinationName: (TransitJourney) -> String = { _ in "your destination" }
    @ObservationIgnored var currentRideProgress: () -> RideProgress? = { nil }
    @ObservationIgnored var liveArrivalForLeg: (TransitJourneyLeg, TransitJourney) -> LiveBusArrival? = { _, _ in nil }
    @ObservationIgnored var liveArrivalForJourney: (TransitJourney) -> LiveBusArrival? = { _ in nil }
    @ObservationIgnored var onStartTrip: (TransitJourney?) -> Void = { _ in }
    @ObservationIgnored var applyReplacedJourney: (TransitJourney, Int, TransitJourneyLeg) -> Void = { _, _, _ in }
    @ObservationIgnored var refreshModel: () -> Void = {}
    @ObservationIgnored var updateRefreshLoop: () -> Void = {}
    @ObservationIgnored var publishWidget: () -> Void = {}
    @ObservationIgnored var beginTripTracking: () -> Void = {}
    @ObservationIgnored var endTripTracking: () -> Void = {}
    @ObservationIgnored var refreshTracking: () -> Void = {}
    @ObservationIgnored var applyWalkingReroute: (WalkingRoute, String, String) -> Void = { _, _, _ in }
    @ObservationIgnored var walkingRoute: ((CLLocationCoordinate2D, CLLocationCoordinate2D) async -> WalkingRoute)?
    @ObservationIgnored var resetFocusTracking: () -> Void = {}
    @ObservationIgnored var resetAutomaticProgressKey: () -> Void = {}

    init(
        reminders: TripReminderScheduler,
        liveActivity: TripLiveActivitySink,
        watchSession: PhoneWatchSession,
        defaults: UserDefaults = .standard,
        remindersEnabled: Bool? = nil,
        store: TransitStore = .shared
    ) {
        self.reminders = reminders
        self.liveActivity = liveActivity
        self.watchSession = watchSession
        self.defaults = defaults
        self.store = store
        if let remindersEnabled {
            self.remindersEnabled = remindersEnabled
        } else if let saved = defaults.object(forKey: StorageKey.tripRemindersEnabled) as? Bool {
            self.remindersEnabled = saved
        } else {
            self.remindersEnabled = true
        }
    }

    deinit {
        waitingTask?.cancel()
        walkingRerouteTask?.cancel()
    }

    func setRemindersEnabled(_ enabled: Bool) {
        guard remindersEnabled != enabled else { return }
        remindersEnabled = enabled
        defaults.set(enabled, forKey: StorageKey.tripRemindersEnabled)
    }

    /// Permission is requested only when the rider starts following a trip.
    /// Returns false without prompting when reminders are switched off.
    func requestAuthorizationIfNeeded() async -> Bool {
        guard remindersEnabled else { return false }
        let granted = await reminders.requestAuthorization()
        notificationsAuthorized = granted
        return granted
    }

    /// Replaces the upcoming per-leg reminders. Cancels everything when the
    /// rider has not granted permission or switched reminders off.
    func reconcileReminders(plans: [TripNotificationPlan], now: Date) {
        guard remindersEnabled, notificationsAuthorized else {
            cancelReminders()
            return
        }
        reminders.reconcile(plans: plans, now: now)
    }

    func cancelReminders() {
        reminders.cancelAll()
    }

    /// How long an arrived Live Activity stays on the Lock Screen before the
    /// system dismisses it automatically.
    static let arrivedDismissalDelay: TimeInterval = 60

    /// Starts, throttles, finishes on arrival or ends the Live Activity.
    /// Returns true when the trip reached the arrival phase so the caller can
    /// stop background location.
    @discardableResult
    func updateLiveActivity(payload: TripActivityPayload?, at current: Date) -> Bool {
        guard let payload else {
            let wasShowing = lastLiveActivityState != nil
            liveActivity.end()
            lastLiveActivityState = nil
            lastLiveActivityUpdate = nil
            if wasShowing {
                watchSession.publish(trip: nil)
            }
            return false
        }

        // Arrival is terminal: finish once with the final content and a timed
        // dismissal, then never start/update another activity for this ride.
        if payload.state.phase == .arrived {
            if lastLiveActivityState?.phase == .arrived {
                return true
            }
            if liveActivity.isActive {
                liveActivity.finish(
                    state: payload.state,
                    staleDate: payload.staleDate,
                    dismissAt: current.addingTimeInterval(Self.arrivedDismissalDelay)
                )
            }
            lastLiveActivityState = payload.state
            lastLiveActivityUpdate = current
            watchSession.publish(trip: WatchTripSnapshot(
                journeyID: payload.attributes.journeyID,
                state: payload.state
            ))
            return true
        }

        if liveActivity.isActive {
            guard LiveActivityUpdatePolicy.shouldUpdate(
                previous: lastLiveActivityState,
                lastUpdate: lastLiveActivityUpdate,
                current: current,
                new: payload.state
            ) else { return false }
            liveActivity.update(state: payload.state, staleDate: payload.staleDate)
        } else {
            liveActivity.start(
                attributes: payload.attributes,
                state: payload.state,
                staleDate: payload.staleDate
            )
        }

        lastLiveActivityState = payload.state
        lastLiveActivityUpdate = current
        watchSession.publish(trip: WatchTripSnapshot(
            journeyID: payload.attributes.journeyID,
            state: payload.state
        ))
        return false
    }

    /// Ends the activity and clears the watch card when a trip is cancelled,
    /// replaced or reset.
    func endLiveActivity() {
        liveActivity.end()
        lastLiveActivityState = nil
        lastLiveActivityUpdate = nil
        watchSession.publish(trip: nil)
    }

    // MARK: - Trip lifecycle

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

    /// Starts navigation for the selected journey (or the nearest vehicle when
    /// only a line is tracked). The pure `TripNavigator` takes over from the
    /// first refresh and drives the navigation card, reminders and activity.
    func startTrip() {
        guard !isRiding else { return }
        let journey = currentJourney()
        if let journey, !LiveCapability.supportsTripActivity(journey) {
            return
        }
        if let journey {
            onStartTrip(journey)
        }
        // When a journey is previewed, follow the live vehicle named in the
        // focused leg's ETA. A journey whose current leg has no live vehicle
        // still follows its schedule; "nearest" is only for line tracking.
        let matched: LiveVehicle? = journey.flatMap { journey -> LiveVehicle? in
            guard let live = liveArrivalForJourney(journey) else { return nil }
            let currentVehicles = vehicles()
            return currentVehicles.first { $0.id == live.id }
                ?? currentVehicles.first { $0.id == live.vehicleID }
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
        resetFocusTracking()
        tripProgress = nil
        tripNavigator = nil
        navigationInstruction = nil
        refreshModel()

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
        cancelWalkingReroute()
        stopRideTracking()
        updateRefreshLoop()
        publishWidget()
    }

    /// Applies the next departure offered after a missed bus: moves the
    /// missed ride leg (and any later legs) onto that trip and resumes waiting.
    func useNextDeparture() {
        guard isRiding,
              let offer = tripNavigator?.missedBus,
              let current = currentJourney(),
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
        applyReplacedJourney(updated, legIndex, newLeg)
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
        resetAutomaticProgressKey()
        refreshModel()
        scheduleLeaveNotificationIfNeeded()
    }

    func startRideTracking() {
        beginTripTracking()
        refreshLiveActivity(at: currentDate())
    }

    func stopRideTracking() {
        tripProgress = nil
        tripNavigator = nil
        navigationInstruction = nil
        resetFocusTracking()
        rideStartedWall = nil
        cancelLeaveNotification()
        endLiveActivity()
        endTripTracking()
        // If the route/directions card is still open, endTripTracking drops
        // back to foreground-only tracking; otherwise the radio idles.
        refreshTracking()
    }

    /// Called after every refresh and when riding starts. The coordinator owns
    /// the throttled ActivityKit lifecycle; the model decides when the trip has
    /// reached its destination so background location can stop.
    func refreshLiveActivity(at current: Date) {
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
        let arrived = updateLiveActivity(
            payload: activityPayload(at: current),
            at: current
        )
        if arrived {
            // Keep the arrival card visible briefly, then the system dismisses
            // it; stop using background location now.
            endTripTracking()
        }
        // Saved places, next departures and the current trip live in one
        // versioned App Group payload. This is a no-op when nothing changed.
        publishWidget()
    }

    /// Builds the one payload both the Live Activity and the watch render from
    /// the current `TripProgress` leg. Any ride mode is allowed; only a current
    /// ANM surface bus can supply live ETA/stops-away data.
    private func activityPayload(at current: Date) -> TripActivityPayload? {
        guard isRiding,
              let journey = currentJourney(),
              let progress = tripProgress,
              let ride = TripActivityBuilder.currentRide(for: journey, progress: progress) else {
            return nil
        }
        let live = liveArrivalForLeg(ride, journey)
        return TripCoordinator.activityPayload(
            journey: journey,
            progress: progress,
            store: store,
            destinationName: destinationName(journey),
            live: live,
            stopsRemaining: tripNavigator?.stopsRemaining ?? currentRideProgress()?.stopsRemaining,
            at: current,
            navigation: navigationInstruction
        )
    }

    // MARK: - Reminders

    func requestNotificationPermissionIfNeeded() {
        guard remindersEnabled else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let granted = await self.requestAuthorizationIfNeeded()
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
    func scheduleLeaveNotificationIfNeeded() {
        let current = currentDate()
        guard isRiding, remindersEnabled, notificationsAuthorized,
              let journey = currentJourney() else {
            cancelLeaveNotification()
            return
        }
        var etas: [String: LiveBusArrival] = [:]
        for leg in journey.rideLegs {
            if let live = liveArrivalForLeg(leg, journey) {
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
                destinationName: destinationName(journey),
                now: current
            )
        } else {
            eventPlans = []
        }
        reconcileReminders(plans: legPlans + eventPlans, now: current)
    }

    func cancelLeaveNotification() {
        cancelReminders()
    }

    // MARK: - Off-route walking

    /// Off-route while walking triggers one automatic re-route from the
    /// rider's current position to the same walking leg's destination.
    func rerouteWalkingIfNeeded(for journey: TransitJourney) {
        guard isRiding,
              let state = tripNavigator,
              state.isOffRoute,
              let leg = TripNavigator.currentWalkingLeg(for: state, in: journey),
              let from = currentLocation(),
              let to = leg.coordinates.last,
              Self.distance(from, to) >= 20 else { return }
        let now = Date()
        if let last = lastWalkingRerouteAt, now.timeIntervalSince(last) < 15 { return }
        lastWalkingRerouteAt = now
        let journeyID = journey.id
        let legID = leg.id
        walkingRerouteTask?.cancel()
        walkingRerouteTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let route: WalkingRoute
            if let walkingRoute = self.walkingRoute {
                route = await walkingRoute(from, to)
            } else {
                route = await WalkingRouter.shared.route(from: from, to: to)
            }
            guard !Task.isCancelled else { return }
            self.applyWalkingReroute(route, journeyID, legID)
        }
    }

    private func cancelWalkingReroute() {
        walkingRerouteTask?.cancel()
        walkingRerouteTask = nil
        lastWalkingRerouteAt = nil
    }

    // MARK: - Vehicle focus

    /// Keeps the followed vehicle in step with `TripProgress`. When the trip
    /// advances to a scheduled leg, there is no vehicle to keep; when it
    /// advances to another live bus, the new leg's arrival is adopted before
    /// the stale-feed fallback can stop the trip.
    func syncFocusVehicleWithCurrentLeg() {
        guard isRiding,
              let journey = currentJourney(),
              let progress = tripProgress,
              journey.rideLegs.indices.contains(progress.rideIndex) else { return }
        let ride = journey.rideLegs[progress.rideIndex]
        let currentVehicles = vehicles()
        guard let live = liveArrivalForLeg(ride, journey) else {
            // While on board, the live ETA for the boarding stop is gone but
            // the same vehicle may still be on the line: keep it so get-off
            // progress survives. A scheduled leg has no matching live vehicle.
            if let focusVehicleID,
               let current = currentVehicles.first(where: { $0.id == focusVehicleID }),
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
        guard let vehicle = currentVehicles.first(where: { $0.id == live.id })
                ?? currentVehicles.first(where: { $0.id == live.vehicleID }) else {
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
        let currentVehicles = vehicles()
        guard !currentVehicles.isEmpty else { return nil }
        guard let location = currentLocation() else { return currentVehicles.first }
        return currentVehicles.min {
            Self.distance($0.coordinate, location) < Self.distance($1.coordinate, location)
        }
    }

    private static func distance(
        _ a: CLLocationCoordinate2D,
        _ b: CLLocationCoordinate2D
    ) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// The current ride leg's real vehicle, never a vehicle from another line
    /// and never a timetable animation pretending to be live.
    func navigationVehicleSnapshot(
        for journey: TransitJourney,
        state: TripNavigator?,
        liveETA: [String: LiveBusArrival]
    ) -> TripVehicleSnapshot? {
        let rideIndex = min(max(state?.rideIndex ?? 0, 0), max(journey.rideLegs.count - 1, 0))
        guard journey.rideLegs.indices.contains(rideIndex) else { return nil }
        let ride = journey.rideLegs[rideIndex]
        var candidates = vehicles().filter {
            $0.isRealtime && $0.routeIndex == ride.routeIndex && ($0.direction == ride.direction)
        }
        if let last = lastFocusVehicle,
           last.isRealtime,
           last.routeIndex == ride.routeIndex,
           last.direction == ride.direction,
           !candidates.contains(where: { $0.id == last.id }) {
            candidates.append(last)
        }
        let live = liveETA[ride.id] ?? liveArrivalForLeg(ride, journey)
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

    func resetFocusVehicleForLegChange() {
        focusVehicleID = nil
        lastFocusVehicle = nil
        focusMissingSince = nil
    }

    /// Keeps a followed vehicle on the map across short feed gaps and stops a
    /// line-only trip once the vehicle has been missing for about three polls.
    func reconcileFocusedVehicle(vehicles: inout [LiveVehicle], missingTTL: TimeInterval) {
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
                   Date().timeIntervalSince(since) > missingTTL {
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

    func resetRideState() {
        isWaiting = false
        avatarTired = false
        isRiding = false
        focusVehicleID = nil
        lastFocusVehicle = nil
        focusMissingSince = nil
        waitingTask?.cancel()
        waitingTask = nil
        cancelWalkingReroute()
        cancelLeaveNotification()
        stopRideTracking()
    }

    // MARK: - Payload builders

    /// The one payload both the Live Activity and the watch render from the
    /// current `TripProgress` leg. Any ride mode is allowed; only a current
    /// ANM surface bus can supply live ETA/stops-away data.
    static func activityPayload(
        journey: TransitJourney,
        progress: TripProgress,
        store: TransitStore,
        destinationName: String,
        live: LiveBusArrival?,
        stopsRemaining: Int?,
        at current: Date,
        navigation: TripNavigationInstruction? = nil
    ) -> TripActivityPayload? {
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
            stopsRemaining: stopsRemaining,
            destinationName: destinationName,
            at: current,
            navigation: navigation
        ) else { return nil }

        return TripActivityPayload(
            attributes: attributes,
            state: state,
            staleDate: TripActivityBuilder.staleDate(for: journey, now: current)
        )
    }

    static func notificationPlans(
        journey: TransitJourney,
        progress: TripProgress?,
        store: TransitStore,
        liveETA: [String: LiveBusArrival],
        now: Date
    ) -> [TripNotificationPlan] {
        TripNotificationPlanner.plans(
            for: journey,
            progress: progress,
            store: store,
            liveETA: liveETA,
            now: now
        )
    }
}
