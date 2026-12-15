import Foundation
import CoreLocation

// MARK: - Coarse location

/// A deliberately coarse location bucket. The app never stores a raw GPS fix
/// for personalisation: `latIndex`/`lonIndex` are rounded to roughly 150 m and
/// `zoneID` is a fixed ~1 km grid id. No reverse-geocoding network call is made.
struct JourneyCell: Codable, Hashable, Sendable {
    /// ~150 m in latitude.
    static let latitudeStep = 0.00135
    /// ~150 m in longitude at Naples' latitude.
    static let longitudeStep = 0.0018
    /// ~1.1 km zone bucket.
    static let zoneLatitudeStep = 0.01
    static let zoneLongitudeStep = 0.013

    let latIndex: Int
    let lonIndex: Int
    let zoneID: String

    static let unknown = JourneyCell(
        latIndex: Int.min,
        lonIndex: Int.min,
        zoneID: "unknown"
    )

    init(latitude: Double, longitude: Double) {
        latIndex = Int((latitude / Self.latitudeStep).rounded())
        lonIndex = Int((longitude / Self.longitudeStep).rounded())
        let zoneLat = Int((latitude / Self.zoneLatitudeStep).rounded())
        let zoneLon = Int((longitude / Self.zoneLongitudeStep).rounded())
        zoneID = "grid-\(zoneLat)-\(zoneLon)"
    }

    init(coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    init(latIndex: Int, lonIndex: Int, zoneID: String) {
        self.latIndex = latIndex
        self.lonIndex = lonIndex
        self.zoneID = zoneID
    }

    var isKnown: Bool { zoneID != "unknown" }

    /// Identity of the ~150 m cell, used for "have I started here before?".
    var cellID: String { "\(latIndex):\(lonIndex)" }

    func isNear(_ other: JourneyCell) -> Bool {
        abs(latIndex - other.latIndex) <= 1 && abs(lonIndex - other.lonIndex) <= 1
    }
}

// MARK: - Recorded option

/// One option exactly as it was shown. Times and modes are enough to replay the
/// decision later; `featureVector` is filled from `JourneyFeatures` so training
/// and ranking cannot drift apart.
struct JourneyOptionSnapshot: Codable, Hashable, Sendable {
    let id: String
    let totalMinutes: Int
    let waitMinutes: Int
    let rideMinutes: Int
    let walkMinutes: Int
    let transfers: Int
    /// Ride modes in order, e.g. `["bus", "metro"]`.
    let modes: [String]
    /// Route short names in order, e.g. `["151", "L2"]`.
    let lines: [String]
    let firstLegMode: String?
    let departure: Date
    /// Real MapKit access-walk minutes when they were already resolved.
    let walkToFirstStopMinutes: Int?
    /// Optional occupancy/crowding, only if a source actually reports it.
    let crowding: Double?
    /// Fixed-order features used by the learner. Nil for migrated legacy rows.
    let featureVector: [Double]?

    init(
        id: String,
        totalMinutes: Int,
        waitMinutes: Int,
        rideMinutes: Int,
        walkMinutes: Int,
        transfers: Int,
        modes: [String],
        lines: [String],
        firstLegMode: String?,
        departure: Date,
        walkToFirstStopMinutes: Int? = nil,
        crowding: Double? = nil,
        featureVector: [Double]? = nil
    ) {
        self.id = id
        self.totalMinutes = totalMinutes
        self.waitMinutes = waitMinutes
        self.rideMinutes = rideMinutes
        self.walkMinutes = walkMinutes
        self.transfers = transfers
        self.modes = modes
        self.lines = lines
        self.firstLegMode = firstLegMode
        self.departure = departure
        self.walkToFirstStopMinutes = walkToFirstStopMinutes
        self.crowding = crowding
        self.featureVector = featureVector
    }
}

// MARK: - Recorded decision

enum DecisionSource: String, Codable, Hashable, Sendable {
    case selected
    case followed
    case legacy
}

/// One shown list + one pick. The chosen option is the positive example; every
/// other shown option is a negative for that decision.
struct JourneyDecision: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let date: Date
    let origin: JourneyCell
    let destination: JourneyCell
    let options: [JourneyOptionSnapshot]
    let chosenOptionID: String
    /// The option the prior/sensible ranking put first when the list appeared.
    let systemFirstOptionID: String?
    /// The personalised suggestion, when the user was shown one.
    let suggestedOptionID: String?
    let wasOverride: Bool
    let source: DecisionSource
    /// Migrated `TravelEvent` rows have no negatives and are only used for
    /// location/time affinity, never for learned weight training.
    let isLegacy: Bool
    /// True when the first suggestion deliberately showed a different mode to
    /// stop a habit becoming a self-fulfilling loop.
    let wasExploration: Bool?

    init(
        id: UUID = UUID(),
        date: Date,
        origin: JourneyCell,
        destination: JourneyCell,
        options: [JourneyOptionSnapshot],
        chosenOptionID: String,
        systemFirstOptionID: String?,
        suggestedOptionID: String? = nil,
        wasOverride: Bool,
        wasExploration: Bool = false,
        source: DecisionSource,
        isLegacy: Bool = false
    ) {
        self.id = id
        self.date = date
        self.origin = origin
        self.destination = destination
        self.options = options
        self.chosenOptionID = chosenOptionID
        self.systemFirstOptionID = systemFirstOptionID
        self.suggestedOptionID = suggestedOptionID
        self.wasOverride = wasOverride
        self.wasExploration = wasExploration
        self.source = source
        self.isLegacy = isLegacy
    }

    var chosenOption: JourneyOptionSnapshot? {
        options.first { $0.id == chosenOptionID }
    }

    var chosenMode: String? { chosenOption?.firstLegMode ?? chosenOption?.modes.first }
    var chosenLines: [String] { chosenOption?.lines ?? [] }

    var suggestedOption: JourneyOptionSnapshot? {
        guard let suggestedOptionID else { return nil }
        return options.first { $0.id == suggestedOptionID }
    }

    var suggestedMode: String? {
        suggestedOption?.firstLegMode ?? suggestedOption?.modes.first
    }
}

// MARK: - Local decision log

/// On-device JSON store for personalised ranking. Nothing leaves the app.
///
/// - newest 2000 decisions are kept (rolling deletion);
/// - the old `TravelEvent` history is imported once as chosen-only legacy rows;
/// - "reset learned" only affects training after the reset instant while
///   "delete history" removes every row and the old key.
final class DecisionLog: @unchecked Sendable {
    static let legacyHistoryKey = StorageKey.travelHistory
    static let migrationKey = StorageKey.decisionLogMigrated
    static let enabledKey = StorageKey.personalisationEnabled
    static let resetAtKey = StorageKey.personalisationResetAt

    private let lock = NSLock()
    private let fileURL: URL
    private let defaults: UserDefaults
    private let maxDecisions: Int
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var stored: [JourneyDecision] = []

    init(
        fileURL: URL? = nil,
        defaults: UserDefaults = .standard,
        maxDecisions: Int = 2000
    ) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.defaults = defaults
        self.maxDecisions = max(1, maxDecisions)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        load()
        migrateLegacyHistoryIfNeeded()
    }

    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("HowToGo", isDirectory: true)
            .appendingPathComponent("decisions.json")
    }

    // MARK: Reading

    var allDecisions: [JourneyDecision] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var count: Int { allDecisions.count }

    var legacyDecisions: [JourneyDecision] {
        allDecisions.filter(\.isLegacy)
    }

    /// Decisions usable for learned weights: non-legacy, with at least two
    /// options and a full feature vector, after the last "reset learned".
    var trainingDecisions: [JourneyDecision] {
        let cutoff = resetAt
        return allDecisions.filter { decision in
            !decision.isLegacy
                && decision.date >= cutoff
                && decision.options.count >= 2
                && decision.options.allSatisfy { $0.featureVector != nil }
                && decision.options.contains { $0.id == decision.chosenOptionID }
        }
    }

    var resetAt: Date {
        defaults.object(forKey: Self.resetAtKey) as? Date ?? .distantPast
    }

    // MARK: Location- and time-conditioned affinity

    /// Share of choices using `mode` from this origin zone at a similar time.
    /// The denominator is smoothed so two trips cannot look like certainty.
    func originModeAffinity(
        mode: String,
        zone: String,
        hour: Int,
        weekend: Bool
    ) -> Double {
        affinity(
            matching: { !$0.isLegacy && $0.origin.zoneID == zone && $0.origin.isKnown },
            mode: mode,
            hour: hour,
            weekend: weekend
        )
    }

    func destinationModeAffinity(
        mode: String,
        zone: String,
        hour: Int,
        weekend: Bool
    ) -> Double {
        affinity(
            matching: { !$0.isLegacy && $0.destination.zoneID == zone && $0.destination.isKnown },
            mode: mode,
            hour: hour,
            weekend: weekend
        )
    }

    func originLineAffinity(
        line: String,
        zone: String,
        hour: Int,
        weekend: Bool
    ) -> Double {
        lineAffinity(
            matching: { !$0.isLegacy && $0.origin.zoneID == zone && $0.origin.isKnown },
            line: line,
            hour: hour,
            weekend: weekend
        )
    }

    func destinationLineAffinity(
        line: String,
        zone: String,
        hour: Int,
        weekend: Bool
    ) -> Double {
        lineAffinity(
            matching: { !$0.isLegacy && $0.destination.zoneID == zone && $0.destination.isKnown },
            line: line,
            hour: hour,
            weekend: weekend
        )
    }

    /// Time-only affinity, including migrated legacy rows. It is deliberately
    /// conditioned on time-of-day/weekend, not a global mode popularity count.
    func timeOfDayModeAffinity(mode: String, hour: Int, weekend: Bool) -> Double {
        let relevant = allDecisions.filter {
            samePeriod($0.date, weekend: weekend)
                && hoursApart(hourOf($0.date), hour) <= 2
        }
        guard !relevant.isEmpty else { return 0 }
        let matches = relevant.filter { $0.chosenMode == mode }.count
        return Double(matches) / Double(relevant.count + 3)
    }

    func recency(forLine line: String) -> Double {
        guard let last = allDecisions.last(where: {
            $0.chosenLines.contains(line)
        }) else { return 0 }
        let hours = max(0, Date().timeIntervalSince(last.date) / 3600)
        return exp(-hours / (24 * 7))
    }

    private func affinity(
        matching predicate: (JourneyDecision) -> Bool,
        mode: String,
        hour: Int,
        weekend: Bool
    ) -> Double {
        let relevant = allDecisions.filter {
            predicate($0)
                && samePeriod($0.date, weekend: weekend)
                && hoursApart(hourOf($0.date), hour) <= 2
        }
        guard !relevant.isEmpty else { return 0 }
        let matches = relevant.filter { $0.chosenMode == mode }.count
        return Double(matches) / Double(relevant.count + 3)
    }

    private func lineAffinity(
        matching predicate: (JourneyDecision) -> Bool,
        line: String,
        hour: Int,
        weekend: Bool
    ) -> Double {
        let relevant = allDecisions.filter {
            predicate($0)
                && samePeriod($0.date, weekend: weekend)
                && hoursApart(hourOf($0.date), hour) <= 2
        }
        guard !relevant.isEmpty else { return 0 }
        let matches = relevant.filter { $0.chosenLines.contains(line) }.count
        return Double(matches) / Double(relevant.count + 3)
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

    // MARK: Writing

    func record(_ decision: JourneyDecision) {
        lock.lock()
        stored.append(decision)
        if stored.count > maxDecisions {
            stored.removeFirst(stored.count - maxDecisions)
        }
        let snapshot = stored
        lock.unlock()
        save(snapshot)
    }

    @discardableResult
    func record(
        date: Date,
        origin: JourneyCell,
        destination: JourneyCell,
        options: [JourneyOptionSnapshot],
        chosenOptionID: String,
        systemFirstOptionID: String?,
        suggestedOptionID: String? = nil,
        wasExploration: Bool = false,
        source: DecisionSource
    ) -> JourneyDecision? {
        guard let chosen = options.first(where: { $0.id == chosenOptionID }) else {
            return nil
        }
        let effectiveSuggested = suggestedOptionID ?? systemFirstOptionID
        let decision = JourneyDecision(
            date: date,
            origin: origin,
            destination: destination,
            options: options,
            chosenOptionID: chosen.id,
            systemFirstOptionID: systemFirstOptionID,
            suggestedOptionID: effectiveSuggested,
            wasOverride: chosen.id != effectiveSuggested,
            wasExploration: wasExploration,
            source: source
        )
        record(decision)
        return decision
    }

    /// Clears learned weights and makes every older decision ineligible for
    /// training, but keeps the rows so affinity/history remains auditable.
    func resetLearned(at date: Date = Date()) {
        defaults.set(date, forKey: Self.resetAtKey)
    }

    /// Deletes every decision, the migrated legacy rows and the old history key.
    func deleteHistory() {
        lock.lock()
        stored = []
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
        defaults.removeObject(forKey: Self.legacyHistoryKey)
        defaults.removeObject(forKey: Self.migrationKey)
        defaults.removeObject(forKey: Self.resetAtKey)
    }

    // MARK: Settings

    var isEnabled: Bool {
        get {
            if defaults.object(forKey: Self.enabledKey) == nil { return true }
            return defaults.bool(forKey: Self.enabledKey)
        }
        set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([JourneyDecision].self, from: data) else {
            return
        }
        stored = Array(decoded.suffix(maxDecisions))
    }

    private func save(_ decisions: [JourneyDecision]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(decisions)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Personalisation is best effort; a failed write must never break
            // route planning or the map.
        }
    }

    // MARK: Legacy migration

    private func migrateLegacyHistoryIfNeeded() {
        guard !defaults.bool(forKey: Self.migrationKey) else { return }
        defer { defaults.set(true, forKey: Self.migrationKey) }
        // The old `TravelHistory` used a plain JSONEncoder (seconds since
        // reference), not ISO-8601. Decode it with the matching strategy.
        let legacyDecoder = JSONDecoder()
        guard let data = defaults.data(forKey: Self.legacyHistoryKey),
              let events = try? legacyDecoder.decode([TravelEvent].self, from: data),
              !events.isEmpty else { return }

        let migrated = events.map { event -> JourneyDecision in
            let option = JourneyOptionSnapshot(
                id: "legacy-\(event.routeID)-\(event.boardingStopID)-\(event.destinationStopID)",
                totalMinutes: 0,
                waitMinutes: 0,
                rideMinutes: 0,
                walkMinutes: 0,
                transfers: 0,
                modes: [event.mode],
                lines: [event.routeID],
                firstLegMode: event.mode,
                departure: event.date,
                walkToFirstStopMinutes: nil,
                crowding: nil,
                featureVector: nil
            )
            return JourneyDecision(
                date: event.date,
                origin: .unknown,
                destination: .unknown,
                options: [option],
                chosenOptionID: option.id,
                systemFirstOptionID: option.id,
                suggestedOptionID: option.id,
                wasOverride: false,
                source: .legacy,
                isLegacy: true
            )
        }

        lock.lock()
        stored.append(contentsOf: migrated)
        if stored.count > maxDecisions {
            stored.removeFirst(stored.count - maxDecisions)
        }
        let snapshot = stored
        lock.unlock()
        save(snapshot)
    }
}
