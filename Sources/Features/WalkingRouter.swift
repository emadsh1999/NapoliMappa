import Foundation
import CoreLocation
import MapKit

/// One turn-by-turn instruction from a real `MKRoute` walking response.
struct WalkingStep: Equatable, Sendable {
    let instruction: String
    let distanceMeters: CLLocationDistance
    let symbol: String

    init(instruction: String, distanceMeters: CLLocationDistance, symbol: String? = nil) {
        self.instruction = instruction
        self.distanceMeters = distanceMeters
        self.symbol = symbol ?? Self.symbol(for: instruction)
    }

    /// MapKit localises instruction text but does not hand back an SF Symbol,
    /// so the manoeuvre is picked from the plain words.
    static func symbol(for instruction: String) -> String {
        let text = instruction.lowercased()
        if text.contains("roundabout") || text.contains("rotatoria") { return "arrow.triangle.turn.up.right.circle" }
        if text.contains("u-turn") || text.contains("inversione") { return "arrow.uturn.down" }
        if text.contains("sharp left") || text.contains("svolta brusca a sinistra") { return "arrow.turn.down.left" }
        if text.contains("sharp right") || text.contains("svolta brusca a destra") { return "arrow.turn.down.right" }
        if text.contains("slight left") || text.contains("leggermente a sinistra") { return "arrow.up.left" }
        if text.contains("slight right") || text.contains("leggermente a destra") { return "arrow.up.right" }
        if text.contains("left") || text.contains("sinistra") { return "arrow.turn.up.left" }
        if text.contains("right") || text.contains("destra") { return "arrow.turn.up.right" }
        if text.contains("destination") || text.contains("destinazione") { return "flag.checkered" }
        return "arrow.up"
    }
}

/// A walking route used to draw and price the access legs of an itinerary.
///
/// `isApproximate` is true only when MapKit could not produce a street route
/// and the app is showing a short, dashed connector instead. It is never used
/// to pretend a long straight line is a real walk.
struct WalkingRoute: Sendable {
    let coordinates: [CLLocationCoordinate2D]
    let distanceMeters: CLLocationDistance
    let minutes: Int
    let isApproximate: Bool
    /// Real turn-by-turn steps from MapKit; empty for a dashed fallback.
    let steps: [WalkingStep]

    init(
        coordinates: [CLLocationCoordinate2D],
        distanceMeters: CLLocationDistance,
        minutes: Int,
        isApproximate: Bool,
        steps: [WalkingStep] = []
    ) {
        self.coordinates = coordinates
        self.distanceMeters = distanceMeters
        self.minutes = minutes
        self.isApproximate = isApproximate
        self.steps = isApproximate ? [] : steps
    }

    static func approximate(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) -> WalkingRoute {
        let distance = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        return WalkingRoute(
            coordinates: [origin, destination],
            distanceMeters: distance,
            minutes: max(1, Int((distance / 80).rounded())),
            isApproximate: true
        )
    }

    static func none(isApproximate: Bool = true) -> WalkingRoute {
        WalkingRoute(coordinates: [], distanceMeters: 0, minutes: 0, isApproximate: isApproximate)
    }

    /// A fallback may only be drawn as a short two-point dashed connector.
    /// This is the last line of defence against a long straight line reaching
    /// the map, even if a caller passes in a route from somewhere else.
    var isDrawable: Bool {
        guard coordinates.count >= 2,
              let first = coordinates.first,
              let last = coordinates.last else { return false }
        guard isApproximate else { return true }
        let length = CLLocation(latitude: first.latitude, longitude: first.longitude)
            .distance(from: CLLocation(latitude: last.latitude, longitude: last.longitude))
        return coordinates.count == 2
            && length > 0
            && length <= WalkingRouter.maxApproximateDistance
    }
}

/// The small piece of a MapKit walking response the router needs. Keeping the
/// boundary this narrow lets unit tests stub success, failure and retries
/// without touching `MKDirections`.
struct MapKitWalkingResult: Sendable {
    let coordinates: [CLLocationCoordinate2D]
    let distanceMeters: CLLocationDistance
    let expectedTravelTime: TimeInterval
    let steps: [WalkingStep]

    init(
        coordinates: [CLLocationCoordinate2D],
        distanceMeters: CLLocationDistance,
        expectedTravelTime: TimeInterval,
        steps: [WalkingStep] = []
    ) {
        self.coordinates = coordinates
        self.distanceMeters = distanceMeters
        self.expectedTravelTime = expectedTravelTime
        self.steps = steps
    }
}

protocol WalkingDirectionsProviding: Sendable {
    func walkingRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async throws -> MapKitWalkingResult?
}

/// Real MapKit implementation. Only this type knows about `MKDirections`.
struct MapKitWalkingDirectionsProvider: WalkingDirectionsProviding {
    func walkingRoute(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async throws -> MapKitWalkingResult? {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
        request.transportType = .walking
        request.requestsAlternateRoutes = false

        let response = try await MKDirections(request: request).calculate()
        guard let route = response.routes.first else { return nil }
        let steps = route.steps.compactMap { step -> WalkingStep? in
            let instruction = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !instruction.isEmpty else { return nil }
            return WalkingStep(instruction: instruction, distanceMeters: step.distance)
        }
        return MapKitWalkingResult(
            coordinates: route.polyline.coordinates,
            distanceMeters: route.distance,
            expectedTravelTime: route.expectedTravelTime,
            steps: steps
        )
    }
}

/// Guards the short dashed fallback against drawing a connector across water.
protocol WalkingWaterChecking: Sendable {
    func crossesWater(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> Bool
}

struct GeocoderWalkingWaterChecker: WalkingWaterChecking {
    func crossesWater(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> Bool {
        await WalkingRouter.crossesWater(from: origin, to: destination)
    }
}

/// Serialises MapKit walking requests, caches successful coordinate pairs and
/// retries transient failures.
///
/// A directions request costs a network round-trip, and the same access leg is
/// drawn again every time an offer is previewed. The cache is keyed by the
/// rounded endpoint pair, so a repeat preview is instant. At most two requests
/// are in flight; the rest wait their turn.
actor WalkingRouter {
    static let shared = WalkingRouter()

    /// Short walk connectors only. A failed long walk is not replaced by a
    /// straight line across the city.
    static let maxApproximateDistance: CLLocationDistance = 600
    static let maximumConcurrentRequests = 2
    static let cacheLifetime: TimeInterval = 60 * 60 * 24

    private struct Key: Hashable {
        let fromLatitude: Int
        let fromLongitude: Int
        let toLatitude: Int
        let toLongitude: Int

        init(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) {
            fromLatitude = Int((origin.latitude * 100_000).rounded())
            fromLongitude = Int((origin.longitude * 100_000).rounded())
            toLatitude = Int((destination.latitude * 100_000).rounded())
            toLongitude = Int((destination.longitude * 100_000).rounded())
        }
    }

    private struct Entry {
        let route: WalkingRoute
        let storedAt: Date
    }

    private let provider: any WalkingDirectionsProviding
    private let waterChecker: any WalkingWaterChecking
    private let retryDelays: [TimeInterval]
    private let cacheLifetime: TimeInterval
    private let maximumConcurrentRequests: Int

    private var cache: [Key: Entry] = [:]
    private var inFlight: [Key: Task<WalkingRoute, Never>] = [:]
    private var activeRequests = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var approximateFallbacks = 0

    init(
        provider: any WalkingDirectionsProviding = MapKitWalkingDirectionsProvider(),
        waterChecker: any WalkingWaterChecking = GeocoderWalkingWaterChecker(),
        retryDelays: [TimeInterval] = [0.4, 1.2],
        cacheLifetime: TimeInterval = WalkingRouter.cacheLifetime,
        maximumConcurrentRequests: Int = WalkingRouter.maximumConcurrentRequests
    ) {
        self.provider = provider
        self.waterChecker = waterChecker
        self.retryDelays = retryDelays
        self.cacheLifetime = cacheLifetime
        self.maximumConcurrentRequests = maximumConcurrentRequests
    }

    func route(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> WalkingRoute {
        let interval = AppLog.walkingSignposter.beginInterval("Walking route")
        defer { AppLog.walkingSignposter.endInterval("Walking route", interval) }
        let key = Key(from: origin, to: destination)

        if let entry = cache[key], Date().timeIntervalSince(entry.storedAt) < cacheLifetime {
            return entry.route
        }
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task { [weak self] in
            guard let self else { return WalkingRoute.none() }
            await self.waitForSlot()
            let route = await self.load(from: origin, to: destination)
            await self.releaseSlot()
            return route
        }
        inFlight[key] = task
        let route = await task.value
        inFlight[key] = nil

        // Cache real routes only. A failed lookup should be retried next time,
        // not frozen for the rest of the day.
        if !route.isApproximate, !route.coordinates.isEmpty {
            cache[key] = Entry(route: route, storedAt: Date())
        }
        return route
    }

    /// Only used by DEBUG diagnostics and tests.
    func approximateFallbackCount() -> Int {
        approximateFallbacks
    }

    // MARK: Request gate

    private func waitForSlot() async {
        if activeRequests < maximumConcurrentRequests {
            activeRequests += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
        }
        activeRequests += 1
    }

    private func releaseSlot() {
        activeRequests = max(0, activeRequests - 1)
        if let next = waiting.first {
            waiting.removeFirst()
            next.resume()
        }
    }

    // MARK: Loading

    private func load(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> WalkingRoute {
        let straightLine = Self.distance(origin, destination)
        guard straightLine >= 20 else { return WalkingRoute.none() }

        let attempts = max(1, retryDelays.count + 1)
        for attempt in 0..<attempts {
            if attempt > 0 {
                let delay = retryDelays[min(attempt - 1, retryDelays.count - 1)]
                if delay > 0 {
                    // 0.4 s, then 1.2 s by default. Long enough to ride out a
                    // dropped network request, short enough not to freeze the
                    // itinerary preview.
                    try? await Task.sleep(for: .milliseconds(Int(delay * 1_000)))
                }
            }

            do {
                guard let result = try await provider.walkingRoute(from: origin, to: destination),
                      Self.isPlausible(
                          coordinates: result.coordinates,
                          from: origin,
                          to: destination,
                          reportedDistance: result.distanceMeters,
                          expectedTravelTime: result.expectedTravelTime
                      ) else { continue }

                return WalkingRoute(
                    coordinates: result.coordinates,
                    distanceMeters: result.distanceMeters,
                    minutes: max(1, Int((result.expectedTravelTime / 60).rounded())),
                    isApproximate: false,
                    steps: result.steps
                )
            } catch {
                continue
            }
        }
        return await makeApproximate(from: origin, to: destination)
    }

    private func makeApproximate(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> WalkingRoute {
        let straightLine = Self.distance(origin, destination)

        // A short dashed connector is honest. A long straight line is not, and
        // a line across water is worse than no line at all.
        guard straightLine <= Self.maxApproximateDistance else { return WalkingRoute.none() }
        let overWater = await waterChecker.crossesWater(from: origin, to: destination)
        guard !overWater else { return WalkingRoute.none() }

        approximateFallbacks += 1
        #if DEBUG
        AppLog.walking.debug(
            "Approximate fallback #\(self.approximateFallbacks, privacy: .public) for \(Int(straightLine), privacy: .public) m"
        )
        #endif
        return .approximate(from: origin, to: destination)
    }

    // MARK: Validation

    /// Rejects a MapKit result that does not describe the requested walk.
    static func isPlausible(
        coordinates: [CLLocationCoordinate2D],
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        reportedDistance: CLLocationDistance,
        expectedTravelTime: TimeInterval
    ) -> Bool {
        guard coordinates.count >= 2,
              reportedDistance > 0,
              expectedTravelTime > 0 else { return false }

        let straightLine = distance(origin, destination)
        guard straightLine >= 20 else { return false }

        guard let first = coordinates.first,
              let last = coordinates.last,
              distance(first, origin) <= 150,
              distance(last, destination) <= 150 else { return false }

        let pathLength = polylineLength(coordinates)
        // A walking route can double back, but three times the straight line
        // plus 400 m is already implausible for a street grid.
        guard pathLength <= straightLine * 3 + 400 else { return false }
        guard abs(pathLength - reportedDistance) <= max(100, reportedDistance * 0.5) else { return false }

        let minutes = expectedTravelTime / 60
        guard minutes >= straightLine / 140,
              minutes <= max(15, pathLength / 35) else { return false }
        return true
    }

    /// Best-effort platform check: ask Apple whether the middle and quarter
    /// points are water. A failed lookup is treated as land; it only guards a
    /// dashed fallback, never a real MapKit route.
    static func crossesWater(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> Bool {
        let samples = [
            midpoint(origin, destination, 0.5),
            midpoint(origin, destination, 0.25),
            midpoint(origin, destination, 0.75)
        ]
        for coordinate in samples {
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            guard let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location),
                  let placemark = placemarks.first else { continue }
            if placemark.ocean != nil || placemark.inlandWater != nil {
                return true
            }
        }
        return false
    }

    // MARK: Geometry

    private static func midpoint(
        _ a: CLLocationCoordinate2D,
        _ b: CLLocationCoordinate2D,
        _ fraction: Double
    ) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * fraction,
            longitude: a.longitude + (b.longitude - a.longitude) * fraction
        )
    }

    static func polylineLength(_ coordinates: [CLLocationCoordinate2D]) -> CLLocationDistance {
        guard coordinates.count >= 2 else { return 0 }
        return zip(coordinates, coordinates.dropFirst()).reduce(0) { total, pair in
            total + distance(pair.0, pair.1)
        }
    }

    private static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
