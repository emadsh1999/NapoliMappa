import Foundation
@preconcurrency import WatchConnectivity
import WatchKit

/// Watch side of the bridge. It only stores what the phone sends; there is no
/// live-data client, GTFS bundle or network call in the watch target.
@MainActor
final class WatchSessionModel: NSObject, ObservableObject {
    @Published private(set) var savedPlaces: [WatchSavedPlace] = []
    @Published private(set) var trip: WatchTripSnapshot?
    @Published private(set) var isReachable = false
    @Published private(set) var routeStatus: String?
    @Published private(set) var isSending = false

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

    override init() {
        super.init()
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    func route(to place: WatchSavedPlace) {
        guard let session else {
            routeStatus = "WatchConnectivity is unavailable"
            play(.failure)
            return
        }
        guard session.activationState == .activated else {
            routeStatus = "Open HowToGo on your iPhone once to connect"
            play(.failure)
            return
        }

        let request = WatchRouteRequest(place: place)
        guard let data = WatchPayloadCodec.encode(request) else {
            routeStatus = "Could not prepare the route"
            play(.failure)
            return
        }
        let payload = [WatchMessageKey.routeRequest: data]

        if session.isReachable {
            isSending = true
            routeStatus = "Sending to iPhone…"
            // Immediate tactile acknowledgement that the tap was registered,
            // then success/failure once the phone replies.
            play(.click)
            session.sendMessage(payload, replyHandler: { [weak self] reply in
                let accepted = reply[WatchMessageKey.requestAccepted] as? Bool ?? false
                Task { @MainActor in
                    self?.isSending = false
                    self?.routeStatus = accepted ? "Route sent to iPhone" : "iPhone could not route"
                    self?.play(accepted ? .success : .failure)
                }
            }, errorHandler: { [weak self] _ in
                Task { @MainActor in
                    self?.isSending = false
                    self?.routeStatus = "Could not reach iPhone"
                    self?.play(.failure)
                }
            })
        } else {
            // The phone app is closed. Queue the request; it is delivered when
            // the phone next runs, and the watch says so instead of pretending
            // directions already appeared.
            session.transferUserInfo(payload)
            routeStatus = "Will route when iPhone connects"
            play(.success)
        }
    }

    private func apply(_ context: [String: Any]) {
        apply(
            savedPlacesData: context[WatchMessageKey.savedPlaces] as? Data,
            tripData: context[WatchMessageKey.trip] as? Data
        )
    }

    private func apply(savedPlacesData: Data?, tripData: Data?) {
        if let data = savedPlacesData,
           let places = WatchPayloadCodec.decode([WatchSavedPlace].self, from: data) {
            savedPlaces = places
        }
        if let data = tripData,
           let snapshot = WatchPayloadCodec.decode(WatchTripSnapshot.self, from: data) {
            trip = snapshot
        } else {
            trip = nil
        }
    }

    private func play(_ type: WKHapticType) {
        WKInterfaceDevice.current().play(type)
    }
}

extension WatchSessionModel: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let context = session.receivedApplicationContext
        let savedPlacesData = context[WatchMessageKey.savedPlaces] as? Data
        let tripData = context[WatchMessageKey.trip] as? Data
        let reachable = session.isReachable
        Task { @MainActor in
            self.isReachable = reachable
            guard activationState == .activated else { return }
            self.apply(savedPlacesData: savedPlacesData, tripData: tripData)
        }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        let savedPlacesData = applicationContext[WatchMessageKey.savedPlaces] as? Data
        let tripData = applicationContext[WatchMessageKey.trip] as? Data
        Task { @MainActor in
            self.apply(savedPlacesData: savedPlacesData, tripData: tripData)
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in
            self.isReachable = reachable
        }
    }
}
