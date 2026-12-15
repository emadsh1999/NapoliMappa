import Foundation
import CoreLocation
import CoreML

// MARK: - Travel history (on-device personalisation)

struct TravelEvent: Codable {
    let date: Date
    let routeID: String
    let direction: Int
    let boardingStopID: String
    let destinationStopID: String
    let mode: String
}

final class TravelHistory: @unchecked Sendable {
    private let storageKey = StorageKey.travelHistory
    private let defaults: UserDefaults
    private(set) var events: [TravelEvent] = []
    private let maxEvents = 500

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([TravelEvent].self, from: data) {
            events = decoded
        }
    }

    func record(_ event: TravelEvent) {
        events.append(event)
        if events.count > maxEvents {
            events.removeFirst(events.count - maxEvents)
        }
        if let data = try? JSONEncoder().encode(events) {
            defaults.set(data, forKey: storageKey)
        }
    }

    var total: Int { events.count }

    /// Share of recent trips using this route around the same hour.
    func routeAffinity(routeID: String, hour: Int, weekend: Bool) -> Double {
        let relevant = events.filter {
            samePeriod($0.date, weekend: weekend) && hoursApart(hourOf($0.date), hour) <= 2
        }
        guard !relevant.isEmpty else { return 0 }
        return Double(relevant.filter { $0.routeID == routeID }.count) / Double(relevant.count + 3)
    }

    func modeAffinity(mode: String, hour: Int, weekend: Bool) -> Double {
        let relevant = events.filter {
            samePeriod($0.date, weekend: weekend) && hoursApart(hourOf($0.date), hour) <= 2
        }
        guard !relevant.isEmpty else { return 0 }
        return Double(relevant.filter { $0.mode == mode }.count) / Double(relevant.count + 3)
    }

    func stopAffinity(stopID: String, hour: Int, weekend: Bool) -> Double {
        let relevant = events.filter {
            samePeriod($0.date, weekend: weekend) && hoursApart(hourOf($0.date), hour) <= 2
        }
        guard !relevant.isEmpty else { return 0 }
        return Double(relevant.filter { $0.destinationStopID == stopID }.count) / Double(relevant.count + 3)
    }

    var familiarity: Double {
        min(log1p(Double(total)) / 5, 1)
    }

    func recency(routeID: String) -> Double {
        guard let last = events.last(where: { $0.routeID == routeID }) else { return 0 }
        let hours = max(0, Date().timeIntervalSince(last.date) / 3600)
        return exp(-hours / (24 * 7))
    }

    private func samePeriod(_ date: Date, weekend: Bool) -> Bool {
        let weekday = TransitClock.calendar.component(.weekday, from: date)
        let isWeekend = weekday == 1 || weekday == 7
        return isWeekend == weekend
    }

    private func hourOf(_ date: Date) -> Int {
        TransitClock.calendar.component(.hour, from: date)
    }

    private func hoursApart(_ a: Int, _ b: Int) -> Int {
        let difference = abs(a - b)
        return min(difference, 24 - difference)
    }
}

// MARK: - Features + Core ML scorer

struct PreferenceFeatures {
    let hour: Int
    let isWeekend: Bool
    let modeAffinity: Double
    let routeAffinity: Double
    let stopAffinity: Double
    let familiarity: Double
    let waitMinutes: Double
    let rideMinutes: Double
    let walkMinutes: Double
    let transfers: Double
    let recency: Double

    /// Must match the order in `scripts/build_preference_model.py`.
    var vector: [Double] {
        let radians = Double(hour % 24) / 24 * 2 * Double.pi
        return [
            sin(radians),
            cos(radians),
            isWeekend ? 1 : 0,
            modeAffinity,
            routeAffinity,
            stopAffinity,
            familiarity,
            min(waitMinutes / 30, 1),
            min(rideMinutes / 60, 1),
            min(walkMinutes / 20, 1),
            transfers,
            recency,
        ]
    }
}

final class PreferenceScorer: @unchecked Sendable {
    // Keep in sync with the generated model; used as a fallback.
    private static let weights: [Double] = [
        0.0, 0.0, 0.1, 1.1, 1.5, 1.0, 0.5, -0.9, -0.6, -0.7, -0.5, 0.6,
    ]
    private static let bias = -0.9

    private let model: MLModel?
    let learner: OnDevicePreferenceLearner

    init(learner: OnDevicePreferenceLearner = OnDevicePreferenceLearner()) {
        self.learner = learner
        if let url = Bundle.main.url(forResource: "PreferenceModel", withExtension: "mlmodelc") {
            model = try? MLModel(contentsOf: url)
        } else {
            model = nil
        }
    }

    var isUsingCoreML: Bool { model != nil }

    var isUsingLearnedModel: Bool { learner.isEnabled }

    var learnedDecisionCount: Int { learner.model?.trainedDecisionCount ?? 0 }

    /// Hand-weighted prior over the shared `JourneyFeatures` vector. Ranking
    /// and training read exactly this vector, so a learned update can only
    /// change the weights, never the meaning of an input.
    ///
    /// Order matches `JourneyFeatures.names`. Negative time/walk/transfer terms
    /// encode "reasonable is better"; the affinity terms are small and only
    /// become meaningful after real choices from the same area/time.
    static let priorWeights: [Double] = [
        0.0, 0.0, 0.1, 0.0,                         // hour sin/cos, weekend, wait-to-departure
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,          // distance + nearest stop per mode + walk access
        0.2, 0.1,                                   // frequent origin, saved destination
        -0.9, -0.4, -0.2, -0.8, -0.9,               // total, wait, ride, walk, transfers
        -0.5, -0.4, -0.6,                           // extra minutes/walk/transfers vs the list
        0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,     // mode flags
        1.0, 0.8, 1.2, 0.8, 0.8,                    // origin/destination/time affinity
        0.4,                                        // recency
    ]
    static let priorBias = -0.6

    func priorScore(_ features: JourneyFeatures) -> Double {
        priorScore(vector: features.vector)
    }

    func priorScore(vector: [Double]) -> Double {
        let logit = zip(vector, Self.priorWeights).reduce(Self.priorBias) { $0 + $1.0 * $1.1 }
        return 1 / (1 + exp(-logit))
    }

    /// Prior plus the bounded learned component. The learned model can only
    /// reorder options the rule layer already accepted.
    func score(_ features: JourneyFeatures, trainingCount: Int) -> Double {
        score(vector: features.vector, trainingCount: trainingCount)
    }

    func score(vector: [Double], trainingCount: Int) -> Double {
        let prior = priorScore(vector: vector)
        return learner.blendedScore(
            prior: prior,
            vector: vector,
            trainingCount: trainingCount
        )
    }

    /// Clears any on-device learned weights. With the round-4 learner this
    /// returns the scorer to the bundled prior; the old bundled model itself is
    /// never overwritten.
    func resetLearnedModel() {
        learner.reset()
    }

    /// Legacy single-line offer score. The journey-list path uses
    /// `priorScore(_:)` on `JourneyFeatures`.
    func score(_ features: PreferenceFeatures) -> Double {
        let vector = features.vector

        if let model,
           let array = try? MLMultiArray(shape: [NSNumber(value: vector.count)], dataType: .double) {
            for (index, value) in vector.enumerated() {
                array[index] = NSNumber(value: value)
            }
            if let input = try? MLDictionaryFeatureProvider(dictionary: [
                "features": MLFeatureValue(multiArray: array),
            ]),
               let output = try? model.prediction(from: input),
               let result = output.featureValue(for: "preference")?.multiArrayValue {
                return result[0].doubleValue
            }
        }

        let logit = zip(vector, Self.weights).reduce(Self.bias) { $0 + $1.0 * $1.1 }
        return 1 / (1 + exp(-logit))
    }
}

// MARK: - Journey offers

struct JourneyOffer: Identifiable {
    let id: String
    let routeIndex: Int
    let directionID: String
    let direction: Int
    let headsign: String
    let boardingStopIndex: Int
    let destinationStopIndex: Int
    let departure: Date
    let rideMinutes: Int
    let walkMinutes: Int
    let stopCount: Int
    var score: Double = 0
}

enum JourneyPlanner {
    static let naplesCenter = CLLocationCoordinate2D(latitude: 40.8442, longitude: 14.2585)

    /// Direct (no-transfer) options that reach the destination stop.
    ///
    /// Naples has several physical platforms per square ("Garibaldi" exists as a
    /// metro, bus and rail stop), so alighting within 350 m of the destination
    /// counts as arriving there. Total walking is added to the offer.
    static func directOffers(
        store: TransitStore,
        from origin: CLLocationCoordinate2D?,
        to destinationStopIndex: Int,
        now: Date
    ) -> [JourneyOffer] {
        let mask = TransitClock.dayMask(for: now)
        let seconds = TransitClock.secondsSinceMidnight(now)
        let origin = origin ?? naplesCenter
        guard let destinationCoordinate = store.stop(at: destinationStopIndex)?.coordinate else { return [] }

        var best: [String: JourneyOffer] = [:]

        for routeIndex in store.routes.indices where store.routes[routeIndex].mode.isRoadTransit
            && store.serviceMask(routeIndex: routeIndex) & mask != 0 {
            for direction in store.directions(for: routeIndex) {
                // Platforms / stops that count as the destination.
                var alightCandidates: [(position: Int, stopIndex: Int, distance: CLLocationDistance)] = []
                for (position, stopIndex) in direction.stopIndices.enumerated() {
                    guard let stop = store.stop(at: stopIndex) else { continue }
                    let d = distance(from: stop.coordinate, to: destinationCoordinate)
                    if d <= 350 {
                        alightCandidates.append((position, stopIndex, d))
                    }
                }
                if alightCandidates.isEmpty,
                   let position = direction.stopIndices.firstIndex(of: destinationStopIndex) {
                    alightCandidates.append((position, destinationStopIndex, 0))
                }
                guard !alightCandidates.isEmpty else { continue }

                var bestOption: (offer: JourneyOffer, total: Int)?

                for candidate in alightCandidates {
                    // Nearest stop to the user that comes before this alighting stop.
                    var boarding: (stopIndex: Int, distance: CLLocationDistance)?
                    for (position, stopIndex) in direction.stopIndices.enumerated() where position < candidate.position {
                        guard let stop = store.stop(at: stopIndex) else { continue }
                        let d = distance(from: stop.coordinate, to: origin)
                        if boarding == nil || d < boarding!.distance {
                            boarding = (stopIndex, d)
                        }
                    }
                    guard let boarding,
                          let next = store.nextArrival(
                              routeIndex: routeIndex,
                              direction: direction.direction,
                              stopIndex: boarding.stopIndex,
                              after: seconds,
                              mask: mask
                          ),
                          let boardingPosition = next.trip.stops.firstIndex(where: { $0.stopIndex == boarding.stopIndex }),
                          let destinationPositionInTrip = next.trip.stops.indices.first(where: {
                              $0 > boardingPosition && next.trip.stops[$0].stopIndex == candidate.stopIndex
                          }) else {
                        continue
                    }

                    let destinationEntry = next.trip.stops[destinationPositionInTrip]
                    let rideMinutes = max(1, (destinationEntry.arrival - next.arrival) / 60)
                    let departure = TransitClock.date(secondsSinceMidnight: next.arrival, on: now)
                    let walkToBoarding = walkingMinutes(boarding.distance)
                    let walkFromAlighting = walkingMinutes(candidate.distance)
                    let waitMinutes = max(0, (next.arrival - seconds)) / 60
                    let totalMinutes = waitMinutes + rideMinutes + walkToBoarding + walkFromAlighting

                    let key = "\(routeIndex)-\(direction.direction)"
                    let offer = JourneyOffer(
                        id: key,
                        routeIndex: routeIndex,
                        directionID: direction.id,
                        direction: direction.direction,
                        headsign: direction.headsign,
                        boardingStopIndex: boarding.stopIndex,
                        destinationStopIndex: candidate.stopIndex,
                        departure: departure,
                        rideMinutes: rideMinutes,
                        walkMinutes: walkToBoarding + walkFromAlighting,
                        stopCount: destinationPositionInTrip - boardingPosition
                    )

                    if bestOption == nil || totalMinutes < bestOption!.total {
                        bestOption = (offer, totalMinutes)
                    }
                }

                guard let offer = bestOption?.offer else { continue }
                let key = "\(routeIndex)-\(direction.direction)"
                if let existing = best[key], existing.departure <= offer.departure { continue }
                best[key] = offer
            }
        }

        return best.values.sorted { $0.departure < $1.departure }
    }

    private static func walkingMinutes(_ meters: CLLocationDistance) -> Int {
        max(0, Int((meters / 80).rounded()))
    }

    private static func distance(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
