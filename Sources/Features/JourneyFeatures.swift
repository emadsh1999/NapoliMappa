import Foundation
import CoreLocation

// MARK: - Context

/// Everything about "this trip right now" that is shared by training and
/// ranking. Coordinates are used to compute distances and are never written to
/// the decision log; only `originCell`/`destinationCell` are stored.
struct JourneyContext: Sendable {
    let now: Date
    let originCell: JourneyCell
    let destinationCell: JourneyCell
    let distanceMeters: Double
    /// Nearest stop serving each mode near the origin, in metres. Missing modes
    /// use `unavailableStopDistance` rather than a fake zero.
    let nearestStopMeters: [String: Double]
    let walkingMinutesToFirstStop: Int?
    let availableModes: Set<String>
    let isFrequentOrigin: Bool
    let isSavedDestination: Bool

    static let unavailableStopDistance: Double = 3_000

    var availableModeCount: Int { availableModes.count }

    static func make(
        now: Date,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        originCell: JourneyCell,
        destinationCell: JourneyCell,
        store: TransitStore,
        savedPlaces: [SavedPlace] = [],
        decisions: DecisionLog? = nil
    ) -> JourneyContext {
        // Only stops within walking reach can beat the "unavailable" sentinel.
        // Scanning this small set once and intersecting it with each route's
        // direction is much cheaper than measuring every stop in the city for
        // every route.
        var nearby: [Int: CLLocationDistance] = [:]
        for entry in store.stops(near: origin, within: unavailableStopDistance) {
            nearby[entry.index] = entry.distance
        }

        var nearest: [String: Double] = [:]
        for (routeIndex, route) in store.routes.enumerated() {
            let key = modeKey(route.mode)
            var best = nearest[key] ?? .greatestFiniteMagnitude
            for direction in store.directions(for: routeIndex) {
                for stopIndex in direction.stopIndices {
                    guard let distance = nearby[stopIndex], distance < best else { continue }
                    best = distance
                }
            }
            if best < .greatestFiniteMagnitude {
                nearest[key] = best
            }
        }

        let available = Set(nearest.compactMap { key, value in
            value <= 1_000 ? key : nil
        })

        let savedCells = savedPlaces.map { JourneyCell(coordinate: $0.coordinate) }
        let savedOrigin = savedCells.contains { $0.isNear(originCell) }
        let savedDestination = savedCells.contains { $0.isNear(destinationCell) }
        let originUses = decisions?.allDecisions.filter {
            !$0.isLegacy && $0.origin.isNear(originCell)
        }.count ?? 0

        return JourneyContext(
            now: now,
            originCell: originCell,
            destinationCell: destinationCell,
            distanceMeters: Self.distance(origin, destination),
            nearestStopMeters: nearest,
            walkingMinutesToFirstStop: nil,
            availableModes: available,
            isFrequentOrigin: savedOrigin || originUses >= 2,
            isSavedDestination: savedDestination
        )
    }

    func withWalkingMinutesToFirstStop(_ minutes: Int?) -> JourneyContext {
        JourneyContext(
            now: now,
            originCell: originCell,
            destinationCell: destinationCell,
            distanceMeters: distanceMeters,
            nearestStopMeters: nearestStopMeters,
            walkingMinutesToFirstStop: minutes,
            availableModes: availableModes,
            isFrequentOrigin: isFrequentOrigin,
            isSavedDestination: isSavedDestination
        )
    }

    func nearestMeters(for mode: TransitMode) -> Double {
        nearestStopMeters[Self.modeKey(mode)] ?? Self.unavailableStopDistance
    }

    static func modeKey(_ mode: TransitMode) -> String {
        switch mode {
        case .bus: return "bus"
        case .trolleybus: return "trolleybus"
        case .tram: return "tram"
        case .metro: return "metro"
        case .rail: return "rail"
        case .funicular: return "funicular"
        case .ferry: return "ferry"
        }
    }

    static func distance(
        _ a: CLLocationCoordinate2D,
        _ b: CLLocationCoordinate2D
    ) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}

// MARK: - Features

/// Fixed-order feature vector for one option in one list. Absolute numbers are
/// kept small and normalised; the three `extra…` fields are relative to the
/// other options shown in the same list, which is what makes a learned choice
/// logical rather than just "more bus".
struct JourneyFeatures: Codable, Hashable, Sendable {
    let hourSin: Double
    let hourCos: Double
    let isWeekend: Double
    let minutesUntilDeparture: Double
    let distanceKm: Double
    let busStopMeters: Double
    let metroStopMeters: Double
    let railStopMeters: Double
    let funicularStopMeters: Double
    let walkToFirstStopMinutes: Double
    let availableModeCount: Double
    let isFrequentOrigin: Double
    let isSavedDestination: Double
    let totalMinutes: Double
    let waitMinutes: Double
    let rideMinutes: Double
    let walkMinutes: Double
    let transfers: Double
    let extraMinutes: Double
    let extraWalking: Double
    let extraTransfers: Double
    let isBus: Double
    let isMetro: Double
    let isRail: Double
    let isTram: Double
    let isFunicular: Double
    let isTrolleybus: Double
    let hasMetroOrRail: Double
    let isMultiModal: Double
    let originZoneModeAffinity: Double
    let destinationZoneModeAffinity: Double
    let originZoneLineAffinity: Double
    let destinationZoneLineAffinity: Double
    let timeOfDayModeAffinity: Double
    let recency: Double

    /// Names in exactly the same order as `vector`, used by the explainability
    /// badge and by the offline replay tests.
    static let names: [String] = [
        "hour_sin", "hour_cos", "is_weekend", "minutes_until_departure",
        "distance_km", "bus_stop_m", "metro_stop_m", "rail_stop_m",
        "funicular_stop_m", "walk_to_first_stop", "available_modes",
        "frequent_origin", "saved_destination", "total_minutes",
        "wait_minutes", "ride_minutes", "walk_minutes", "transfers",
        "extra_minutes", "extra_walking", "extra_transfers",
        "is_bus", "is_metro", "is_rail", "is_tram", "is_funicular",
        "is_trolleybus", "has_metro_or_rail", "is_multi_modal",
        "origin_mode_affinity", "destination_mode_affinity",
        "origin_line_affinity", "destination_line_affinity",
        "time_mode_affinity", "recency",
    ]

    var vector: [Double] {
        [
            hourSin, hourCos, isWeekend, minutesUntilDeparture,
            distanceKm, busStopMeters, metroStopMeters, railStopMeters,
            funicularStopMeters, walkToFirstStopMinutes, availableModeCount,
            isFrequentOrigin, isSavedDestination, totalMinutes,
            waitMinutes, rideMinutes, walkMinutes, transfers,
            extraMinutes, extraWalking, extraTransfers,
            isBus, isMetro, isRail, isTram, isFunicular,
            isTrolleybus, hasMetroOrRail, isMultiModal,
            originZoneModeAffinity, destinationZoneModeAffinity,
            originZoneLineAffinity, destinationZoneLineAffinity,
            timeOfDayModeAffinity, recency,
        ]
    }

    subscript(index: Int) -> Double { vector[index] }

    static func make(
        for journey: TransitJourney,
        in journeys: [TransitJourney],
        context: JourneyContext,
        store: TransitStore,
        decisions: DecisionLog? = nil
    ) -> JourneyFeatures {
        let ride = journey.primaryRide
        let mode = ride?.mode ?? .bus
        let modeKey = JourneyContext.modeKey(mode)
        let line = ride?.routeShortName
            ?? ride?.routeIndex.flatMap { store.route(at: $0)?.shortName }
            ?? ""
        let hour = TransitClock.calendar.component(.hour, from: context.now)
        let weekday = TransitClock.calendar.component(.weekday, from: context.now)
        let weekend = weekday == 1 || weekday == 7

        let fastest = journeys.map(\.totalMinutes).min() ?? journey.totalMinutes
        let leastWalk = journeys.map(\.walkMinutes).min() ?? journey.walkMinutes
        let fewestTransfers = journeys.map(\.transferCount).min() ?? journey.transferCount
        let timeUntilDeparture = max(0, journey.departure.timeIntervalSince(context.now) / 60)

        let radians = Double(hour % 24) / 24 * 2 * Double.pi
        let rides = journey.rideLegs
        let allModes = Set(rides.compactMap(\.mode))

        func cap(_ value: Double, _ scale: Double, _ maximum: Double = 1.5) -> Double {
            min(max(value / scale, 0), maximum)
        }

        return JourneyFeatures(
            hourSin: sin(radians),
            hourCos: cos(radians),
            isWeekend: weekend ? 1 : 0,
            minutesUntilDeparture: cap(timeUntilDeparture, 60, 2),
            distanceKm: cap(context.distanceMeters / 1_000, 20, 2),
            busStopMeters: cap(context.nearestMeters(for: .bus), 1_200),
            metroStopMeters: cap(context.nearestMeters(for: .metro), 1_200),
            railStopMeters: cap(context.nearestMeters(for: .rail), 1_200),
            funicularStopMeters: cap(context.nearestMeters(for: .funicular), 1_200),
            walkToFirstStopMinutes: cap(
                Double(context.walkingMinutesToFirstStop
                    ?? journey.legs.first?.minutes
                    ?? 0),
                20,
                2
            ),
            availableModeCount: min(Double(context.availableModeCount) / 6, 1),
            isFrequentOrigin: context.isFrequentOrigin ? 1 : 0,
            isSavedDestination: context.isSavedDestination ? 1 : 0,
            totalMinutes: cap(Double(journey.totalMinutes), 60),
            waitMinutes: cap(Double(journey.waitMinutes), 30),
            rideMinutes: cap(Double(rides.reduce(0) { $0 + $1.minutes }), 60),
            walkMinutes: cap(Double(journey.walkMinutes), 20),
            transfers: min(Double(journey.transferCount) / 3, 1),
            extraMinutes: cap(Double(max(0, journey.totalMinutes - fastest)), 30),
            extraWalking: cap(Double(max(0, journey.walkMinutes - leastWalk)), 20),
            extraTransfers: min(Double(max(0, journey.transferCount - fewestTransfers)) / 2, 1),
            isBus: mode == .bus ? 1 : 0,
            isMetro: mode == .metro ? 1 : 0,
            isRail: mode == .rail ? 1 : 0,
            isTram: mode == .tram ? 1 : 0,
            isFunicular: mode == .funicular ? 1 : 0,
            isTrolleybus: mode == .trolleybus ? 1 : 0,
            hasMetroOrRail: allModes.contains(.metro) || allModes.contains(.rail) ? 1 : 0,
            isMultiModal: rides.count > 1 ? 1 : 0,
            originZoneModeAffinity: decisions?.originModeAffinity(
                mode: modeKey,
                zone: context.originCell.zoneID,
                hour: hour,
                weekend: weekend
            ) ?? 0,
            destinationZoneModeAffinity: decisions?.destinationModeAffinity(
                mode: modeKey,
                zone: context.destinationCell.zoneID,
                hour: hour,
                weekend: weekend
            ) ?? 0,
            originZoneLineAffinity: decisions?.originLineAffinity(
                line: line,
                zone: context.originCell.zoneID,
                hour: hour,
                weekend: weekend
            ) ?? 0,
            destinationZoneLineAffinity: decisions?.destinationLineAffinity(
                line: line,
                zone: context.destinationCell.zoneID,
                hour: hour,
                weekend: weekend
            ) ?? 0,
            timeOfDayModeAffinity: decisions?.timeOfDayModeAffinity(
                mode: modeKey,
                hour: hour,
                weekend: weekend
            ) ?? 0,
            recency: decisions?.recency(forLine: line) ?? 0
        )
    }
}
