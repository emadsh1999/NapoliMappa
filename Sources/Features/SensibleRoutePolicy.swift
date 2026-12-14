import Foundation
import CoreLocation

/// Decides which planned journeys are worth showing.
///
/// The search is deliberately generous: it walks to a handful of stops, tries
/// three rides and keeps alternatives. That is useful for finding options, but
/// it also produces trips no rider would take — a 30-minute walk to save five
/// minutes on the bus, a 25-minute wait at a lonely stop, or a one-stop ride
/// that exists only to reach another line.
///
/// The rules below are applied in order, and the limits relax one group at a
/// time. A city-centre trip keeps the strict limits; a trip from the edge of
/// Naples can still fall back to the reasonable option instead of showing an
/// empty list.
enum SensibleRoutePolicy {
    // MARK: Limits

    /// Walking is the least comfortable part of a transit trip.
    static let maxTotalWalkMinutes = 25
    /// Unless nothing else works, do not start with a quarter-hour walk.
    static let maxFirstWalkMinutes = 12
    /// The total may be 50% longer than the fastest option, plus ten minutes.
    static let maxDurationRatio = 1.5
    static let maxDurationExtraMinutes = 10
    /// A ride may drift away from the destination by this much (bus loops,
    /// one-way streets, a bridge) before it counts as backtracking.
    static let maxBacktrackMetres: CLLocationDistance = 400
    /// A non-final ride of one stop is only a walk to the next line.
    static let minTransferRideStops = 2
    /// At most one change that requires walking between two different stops.
    static let maxWalkingTransfers = 1
    static let maxTransferWaitMinutes = 20
    /// A journey up to this much slower wins if it needs fewer transfers.
    static let fewerTransfersSlackMinutes = 5

    // MARK: Metrics

    /// Everything the policy needs to know about a journey, exposed so tests
    /// can assert on the reasoning rather than on an opaque boolean.
    struct Metrics {
        let firstWalkMinutes: Int
        let totalWalkMinutes: Int
        let walkingTransfers: Int
        let longestTransferWaitMinutes: Int
        let shortestTransferRideStops: Int
        let backtrackMetres: CLLocationDistance
    }

    static func metrics(for journey: TransitJourney, store: TransitStore) -> Metrics {
        let legs = journey.legs
        let firstWalk = legs.first?.kind == .walk ? legs.first?.minutes ?? 0 : 0
        let totalWalk = legs
            .filter { $0.kind == .walk }
            .reduce(0) { $0 + $1.minutes }

        var walkingTransfers = 0
        for (index, leg) in legs.enumerated() where leg.kind == .walk {
            guard index > 0, index < legs.count - 1 else { continue }
            guard let start = leg.coordinates.first,
                  let end = leg.coordinates.last else { continue }
            if distance(start, end) > 30 {
                walkingTransfers += 1
            }
        }

        let rides = legs.filter { $0.kind == .ride }
        var longestWait = 0
        for index in 1..<max(rides.count, 1) {
            guard let previousArrival = rides[index - 1].arrival,
                  let departure = rides[index].departure else { continue }
            let wait = max(0, Int((departure.timeIntervalSince(previousArrival) / 60).rounded()))
            longestWait = max(longestWait, wait)
        }

        let transferRides = rides.dropLast()
        let shortestTransferRide = transferRides.map(\.stopCount).min() ?? Int.max

        var backtrack: CLLocationDistance = 0
        if let destination = legs.last?.coordinates.last {
            for ride in rides {
                guard let board = ride.coordinates.first,
                      let alight = ride.coordinates.last else { continue }
                let before = distance(board, destination)
                let after = distance(alight, destination)
                backtrack = max(backtrack, after - before)
            }
        }

        return Metrics(
            firstWalkMinutes: firstWalk,
            totalWalkMinutes: totalWalk,
            walkingTransfers: walkingTransfers,
            longestTransferWaitMinutes: longestWait,
            shortestTransferRideStops: shortestTransferRide,
            backtrackMetres: backtrack
        )
    }

    // MARK: Filtering

    /// Returns the journeys a rider would consider, relaxing the limits only
    /// when a stricter pass would show nothing.
    static func filter(_ journeys: [TransitJourney], store: TransitStore) -> [TransitJourney] {
        guard let fastest = journeys.map(\.totalMinutes).min() else { return [] }

        // A one-stop ride that is not the final ride is never useful, even when
        // it is the only option: it is a walk dressed up as a bus.
        let hard = journeys.filter { !hasTransferOnlyRide($0) }
        guard !hard.isEmpty else { return [] }

        for limits in relaxationLevels() {
            let result = hard.filter {
                isSensible($0, fastestMinutes: fastest, store: store, limits: limits)
            }
            if !result.isEmpty { return result }
        }
        return hard
    }

    /// Strict rules, used by tests and by the first pass of `filter`.
    static func isSensible(_ journey: TransitJourney, fastestMinutes: Int, store: TransitStore) -> Bool {
        isSensible(journey, fastestMinutes: fastestMinutes, store: store, limits: relaxationLevels()[0])
    }

    /// Reorders a ranked list so a journey up to five minutes slower wins when
    /// it has fewer transfers. The fastest option is not necessarily first any
    /// more: changing lines is the part riders dislike most.
    static func preferFewerTransfers(_ journeys: [TransitJourney]) -> [TransitJourney] {
        guard journeys.count > 1 else { return journeys }
        let ordered = journeys.sorted {
            if $0.totalMinutes != $1.totalMinutes { return $0.totalMinutes < $1.totalMinutes }
            return $0.transferCount < $1.transferCount
        }

        var result: [TransitJourney] = []
        for journey in ordered {
            if let index = result.firstIndex(where: { existing in
                existing.transferCount > journey.transferCount
                    && existing.totalMinutes <= journey.totalMinutes
                    && journey.totalMinutes - existing.totalMinutes <= fewerTransfersSlackMinutes
            }) {
                result.insert(journey, at: index)
            } else {
                result.append(journey)
            }
        }
        return result
    }

    // MARK: Limits

    private struct Limits {
        let firstWalk: Int?
        let totalWalk: Int
        let ratio: Double
        let extraMinutes: Int
        let walkingTransfers: Int
        let transferWait: Int
        let backtrack: CLLocationDistance?
    }

    /// Progressive relaxation: first let the opening walk grow, then loosen
    /// the overall walking/duration limits, then stop enforcing the soft ones.
    private static func relaxationLevels() -> [Limits] {
        [
            Limits(
                firstWalk: maxFirstWalkMinutes,
                totalWalk: maxTotalWalkMinutes,
                ratio: maxDurationRatio,
                extraMinutes: maxDurationExtraMinutes,
                walkingTransfers: maxWalkingTransfers,
                transferWait: maxTransferWaitMinutes,
                backtrack: maxBacktrackMetres
            ),
            Limits(
                firstWalk: nil,
                totalWalk: maxTotalWalkMinutes,
                ratio: maxDurationRatio,
                extraMinutes: maxDurationExtraMinutes,
                walkingTransfers: maxWalkingTransfers,
                transferWait: maxTransferWaitMinutes,
                backtrack: maxBacktrackMetres * 2
            ),
            Limits(
                firstWalk: nil,
                totalWalk: 35,
                ratio: 2.0,
                extraMinutes: 20,
                walkingTransfers: 2,
                transferWait: 30,
                backtrack: nil
            ),
        ]
    }

    private static func isSensible(
        _ journey: TransitJourney,
        fastestMinutes: Int,
        store: TransitStore,
        limits: Limits
    ) -> Bool {
        guard !hasTransferOnlyRide(journey) else { return false }

        let metrics = metrics(for: journey, store: store)
        if let firstWalk = limits.firstWalk,
           metrics.firstWalkMinutes > firstWalk {
            return false
        }
        guard metrics.totalWalkMinutes <= limits.totalWalk else { return false }
        guard metrics.walkingTransfers <= limits.walkingTransfers else { return false }
        guard metrics.longestTransferWaitMinutes <= limits.transferWait else { return false }
        if let backtrack = limits.backtrack,
           metrics.backtrackMetres > backtrack {
            return false
        }

        let limit = Int(Double(fastestMinutes) * limits.ratio) + limits.extraMinutes
        guard journey.totalMinutes <= limit else { return false }
        guard journey.totalMinutes >= journey.walkMinutes else { return false }
        return true
    }

    private static func hasTransferOnlyRide(_ journey: TransitJourney) -> Bool {
        let rides = journey.rideLegs
        guard rides.count > 1 else { return false }
        return rides.dropLast().contains { $0.stopCount < minTransferRideStops }
    }

    private static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
