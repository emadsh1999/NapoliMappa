import Foundation
@preconcurrency import WatchConnectivity

/// Phone side of the watch bridge. The watch is a display and a remote control
/// for saved-place routing; every transit lookup stays in the app.
///
/// `WCSessionDelegate` callbacks arrive on a background queue. The class is
/// main-actor isolated; each callback hops to the main actor before mutating
/// `latestPlaces`/`latestTrip` or invoking `onRouteRequest`.
@MainActor
final class PhoneWatchSession: NSObject {
    /// Called on the main queue when the watch asks for directions. The reply
    /// reports whether the phone accepted the request.
    var onRouteRequest: ((WatchRouteRequest, @escaping (Bool) -> Void) -> Void)?

    private var latestPlaces: [WatchSavedPlace] = []
    private var latestTrip: WatchTripSnapshot?
    private var didActivate = false
    private var lastSignature: String?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    func activate() {
        guard let session, !didActivate else { return }
        didActivate = true
        session.delegate = self
        session.activate()
    }

    func publish(savedPlaces places: [SavedPlace]) {
        latestPlaces = places.map(WatchSavedPlace.init)
        pushContext()
    }

    func publish(trip: WatchTripSnapshot?) {
        latestTrip = trip
        pushContext()
    }

    /// `updateApplicationContext` replaces the previous state, so the watch
    /// always shows the latest saved list and active trip, not a queue of
    /// stale snapshots.
    private func pushContext() {
        guard let session,
              session.activationState == .activated,
              session.isPaired else { return }
        var context: [String: Any] = [:]
        if let data = WatchPayloadCodec.encode(latestPlaces) {
            context[WatchMessageKey.savedPlaces] = data
        }
        if let latestTrip, let data = WatchPayloadCodec.encode(latestTrip) {
            context[WatchMessageKey.trip] = data
        }
        guard !context.isEmpty else { return }
        // The app refreshes every second. Only push when the visible payload
        // actually changed, so the watch is not woken for identical content.
        let signature = context
            .sorted { $0.key < $1.key }
            .map { "\($0.key):\((($0.value as? Data)?.base64EncodedString()) ?? "")" }
            .joined(separator: "|")
        guard signature != lastSignature else { return }
        lastSignature = signature
        try? session.updateApplicationContext(context)
    }

    private func handleRouteRequest(
        _ request: WatchRouteRequest,
        reply: ((Bool) -> Void)?
    ) {
        guard let onRouteRequest else {
            reply?(false)
            return
        }
        onRouteRequest(request) { accepted in
            reply?(accepted)
        }
    }
}

extension PhoneWatchSession: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        Task { @MainActor [weak self] in
            // A newly paired or reinstalled watch has no context yet; do not
            // let the deduplication signature suppress the first full sync.
            self?.lastSignature = nil
            self?.pushContext()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switching watches deactivates the session; reactivate for the new one.
        session.activate()
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        // The reply handler is invoked exactly once on the main actor below.
        nonisolated(unsafe) let replyHandler = replyHandler
        guard let data = message[WatchMessageKey.routeRequest] as? Data,
              let request = WatchPayloadCodec.decode(WatchRouteRequest.self, from: data) else {
            Task { @MainActor in
                replyHandler([WatchMessageKey.requestAccepted: false])
            }
            return
        }
        Task { @MainActor [weak self] in
            guard let self else {
                replyHandler([WatchMessageKey.requestAccepted: false])
                return
            }
            self.handleRouteRequest(request) { accepted in
                replyHandler([WatchMessageKey.requestAccepted: accepted])
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        // Queued while the phone app was not running; route silently.
        guard let data = userInfo[WatchMessageKey.routeRequest] as? Data,
              let request = WatchPayloadCodec.decode(WatchRouteRequest.self, from: data) else {
            return
        }
        Task { @MainActor [weak self] in
            self?.handleRouteRequest(request, reply: nil)
        }
    }
}

extension WatchTripSnapshot {
    /// Adapts the Live Activity payload. The watch gets the same phase, line,
    /// stops and live flags, just without ActivityKit.
    init(journeyID: String, state: TripActivityAttributes.ContentState) {
        self.init(
            journeyID: journeyID,
            phase: WatchTripPhase(rawValue: state.phase.rawValue) ?? .waitingAtStop,
            routeShortName: state.routeShortName,
            headsign: state.headsign,
            lineColorHex: state.lineColorHex,
            boardingStopName: state.boardingStopName,
            alightingStopName: state.alightingStopName,
            departure: state.departure,
            arrival: state.arrival,
            updatedAt: state.updatedAt,
            minutesToDeparture: state.minutesToDeparture,
            stopsRemaining: state.stopsRemaining,
            stopsAway: state.stopsAway,
            message: state.message,
            isRealtime: state.isRealtime,
            legIndex: state.legIndex,
            legCount: state.legCount
        )
    }
}
