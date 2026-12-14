import Foundation
import CoreLocation
import MapKit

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

    private var cache: [Key: Entry] = [:]
    private var inFlight: [Key: Task<WalkingRoute, Never>] = [:]
    private var activeRequests = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var approximateFallbacks = 0

    func route(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> WalkingRoute {
        let key = Key(from: origin, to: destination)

        if let entry = cache[key], Date().timeIntervalSince(entry.storedAt) < Self.cacheLifetime {
            return entry.route
        }
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task { [weak self] in
            guard let self else { return WalkingRoute.none() }
            await self.waitForSlot()
            let route = await Self.load(from: origin, to: destination, fallback: {
                await self.makeApproximate(from: origin, to: destination)
            })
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
        if activeRequests < Self.maximumConcurrentRequests {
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

    private static func load(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        fallback: () async -> WalkingRoute
    ) async -> WalkingRoute {
        let straightLine = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        guard straightLine >= 20 else { return WalkingRoute.none() }

        for attempt in 0..<3 {
            if attempt > 0 {
                // 0.4 s, then 1.2 s. Long enough to ride out a dropped network
                // request, short enough not to freeze the itinerary preview.
                try? await Task.sleep(for: .milliseconds(attempt == 1 ? 400 : 1_200))
            }

            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
            request.transportType = .walking
            request.requestsAlternateRoutes = false

            do {
                let response = try await MKDirections(request: request).calculate()
                guard let route = response.routes.first else { continue }
                let coordinates = route.polyline.coordinates
                guard isPlausible(
                    coordinates: coordinates,
                    from: origin,
                    to: destination,
                    reportedDistance: route.distance,
                    expectedTravelTime: route.expectedTravelTime
                ) else { continue }

                return WalkingRoute(
                    coordinates: coordinates,
                    distanceMeters: route.distance,
                    minutes: max(1, Int((route.expectedTravelTime / 60).rounded())),
                    isApproximate: false
                )
            } catch {
                continue
            }
        }
        return await fallback()
    }

    private func makeApproximate(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) async -> WalkingRoute {
        let distance = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))

        // A short dashed connector is honest. A long straight line is not, and
        // a line across water is worse than no line at all.
        guard distance <= Self.maxApproximateDistance else { return WalkingRoute.none() }
        let overWater = await Self.crossesWater(from: origin, to: destination)
        guard !overWater else { return WalkingRoute.none() }

        approximateFallbacks += 1
        #if DEBUG
        print("[WALK] approximate fallback #\(approximateFallbacks) for \(Int(distance)) m")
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

        let straightLine = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        guard straightLine >= 20 else { return false }

        guard distance(coordinates.first!, origin) <= 150,
              distance(coordinates.last!, destination) <= 150 else { return false }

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
