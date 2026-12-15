import SwiftUI
import MapKit
import CoreLocation

// MARK: - Mode picker

struct TravelModePicker: View {
    let selection: TravelMode
    let onSelect: (TravelMode) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TravelMode.allCases) { mode in
                Button {
                    onSelect(mode)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: mode.symbol)
                            .font(.system(size: 17, weight: .semibold))
                        Text(mode.title)
                            .font(.caption2.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(selection == mode ? Color.white : Color.primary)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selection == mode ? Color.accentColor : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
            }
        }
        .padding(4)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Directions sheet

struct DirectionsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let destination = model.destinationPlace {
                    destinationStrip(destination)
                    modeStrip
                    Divider()
                    results
                } else {
                    ContentUnavailableView(
                        "Choose a destination",
                        systemImage: "mappin.and.ellipse",
                        description: Text("Search for a place to see directions.")
                    )
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Directions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { model.closeDirections() }
                }
            }
        }
    }

    // MARK: Destination + modes

    private func destinationStrip(_ destination: RoutePlace) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "mappin.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 2) {
                Text(destination.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(destination.subtitle ?? "Destination")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("Change") {
                model.changeDestination()
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var modeStrip: some View {
        TravelModePicker(selection: model.directionsMode) { mode in
            model.setDirectionsMode(mode)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        if model.isPlanningDirections {
            VStack(spacing: 14) {
                ProgressView()
                Text("Finding the best routes…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.directionsError {
            ContentUnavailableView(
                "No route found",
                systemImage: "exclamationmark.triangle",
                description: Text(error)
            )
        } else if model.directionsMode == .transit {
            transitResults
        } else {
            routeResults
        }
    }

    private var transitResults: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if model.transitJourneys.isEmpty {
                    ContentUnavailableView(
                        "No public transport route",
                        systemImage: "bus",
                        description: Text("Nothing sensible runs in the next hour. Try a car, a walk or a bike.")
                    )
                    .padding(.top, 30)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text(
                            model.personalisationEnabled && model.isLearningPreferences
                                ? "Learning your preferences: \(model.personalisationTrainingCount) trips"
                                : "Sensible routes, with fewer changes preferred."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)

                    ForEach(model.transitJourneys) { journey in
                        TransitJourneyRow(
                            model: model,
                            journey: journey,
                            isSelected: model.selectedJourney?.id == journey.id,
                            onSelect: { model.selectJourney(journey) }
                        )
                    }
                }
            }
            .padding(16)
        }
    }

    private var routeResults: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let plan = model.bestRoutePlan {
                    Button {
                        model.selectRoutePlan(plan)
                    } label: {
                        RoutePlanCard(plan: plan, mode: model.directionsMode, isSelected: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    ContentUnavailableView(
                        "No route found",
                        systemImage: model.directionsMode.symbol,
                        description: Text("Try another destination.")
                    )
                    .padding(.top, 30)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Transit journey row

struct TransitJourneyRow: View {
    @ObservedObject var model: AppModel
    let journey: TransitJourney
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.timeFormatter.string(from: journey.departure))
                    .font(.headline)
                Text("→")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(Self.timeFormatter.string(from: journey.arrival))
                    .font(.headline)

                Text(journey.totalText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    if journey.isRecommended {
                        badge("Best for you", color: .accentColor)
                    }
                    if let reason = journey.personalisationReason,
                       reason != "Fastest",
                       journey.isRecommended {
                        badge(reason, color: .blue)
                    }
                    if journey.isFastest {
                        badge("Fastest", color: .green)
                    }
                }
            }

            HStack(spacing: 6) {
                ForEach(journey.rideLegs) { leg in
                    routeBadge(leg)
                    if leg.id != journey.rideLegs.last?.id {
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                if journey.transferCount > 0 {
                    Text("· \(journey.transferCount) transfer\(journey.transferCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 12) {
                Label("\(journey.walkMinutes) min walk", systemImage: "figure.walk")
                Label("\(journey.waitMinutes) min wait", systemImage: "clock")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let live = model.liveArrival(forJourney: journey) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text("LIVE \(live.routeShortName)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.green)
                    Text("· vehicle \(live.vehicleLabel ?? "—") in \(live.minutes) min at \(live.boardingStopName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let stopsAway = live.stopsAway {
                        Text(stopsAway == 0
                             ? "At your stop"
                             : "\(stopsAway) stop\(stopsAway == 1 ? "" : "s") away")
                    }
                    if let leaveIn = live.leaveInMinutes {
                        Text(leaveIn <= 0 ? "Leave now" : "Leave in \(leaveIn) min")
                            .foregroundStyle(leaveIn <= 0 ? Color.orange : Color.secondary)
                    }
                }
                .font(.caption2.weight(.semibold))
            } else if !isSelected,
                      let ride = journey.primaryRide,
                      let departure = ride.departure {
                Text("Board \(ride.routeShortName ?? "") at \(Self.timeFormatter.string(from: departure)) · \(Self.stopName(model, ride.boardingStopIndex))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let transfer = journey.transfers.first, !isSelected {
                Text("Transfer to \(transfer.routeShortName) at \(transfer.stopName)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            if isSelected {
                Divider()
                    .padding(.vertical, 2)
                TransitItinerary(model: model, journey: journey)
                Button {
                    model.closeDirections()
                } label: {
                    Label("Show on map", systemImage: "map")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private func routeBadge(_ leg: TransitJourneyLeg) -> some View {
        let color = routeColor(for: leg.routeIndex)
        return HStack(spacing: 4) {
            Text(leg.mode?.emoji ?? "🚌")
                .font(.caption2)
            Text(leg.routeShortName ?? "?")
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.13), in: Capsule())
    }

    private func routeColor(for routeIndex: Int?) -> Color {
        RouteColor.forRouteIndex(routeIndex, store: model.store)?.color ?? .accentColor
    }

    private static func stopName(_ model: AppModel, _ index: Int?) -> String {
        guard let index, let stop = model.store.stop(at: index) else { return "the stop" }
        return stop.name
    }

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        return formatter
    }()
}

// MARK: - Step-by-step itinerary

/// Door-to-door breakdown of a selected option: the walk to the stop, each
/// line with its boarding and alighting stop, any change, and the final walk.
struct TransitItinerary: View {
    @ObservedObject var model: AppModel
    let journey: TransitJourney

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.isLoadingWalkingRoutes {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Finding walking routes…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
            }
            ForEach(Array(journey.legs.enumerated()), id: \.element.id) { index, leg in
                legRow(leg)
                if index < journey.legs.count - 1 {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.18))
                        .frame(width: 2, height: 12)
                        .padding(.leading, 13)
                }
            }
        }
    }

    @ViewBuilder
    private func legRow(_ leg: TransitJourneyLeg) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if model.walkingLegState(leg) == .loading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol(for: leg))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(iconColor(for: leg))
                }
            }
            .frame(width: 28, height: 28)
            .background(iconColor(for: leg).opacity(0.13), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                if leg.kind == .ride {
                    HStack(spacing: 6) {
                        routeBadge(leg)
                        Text(leg.headsign?.isEmpty == false ? "toward \(leg.headsign!)" : leg.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if model.focusedLegID == leg.id {
                            Text("CURRENT")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.13), in: Capsule())
                        }
                    }
                    if let boarding = stopName(leg.boardingStopIndex) {
                        Text("Board at \(boarding)\(timeSuffix(leg.departure))")
                            .font(.caption)
                            .lineLimit(2)
                    }
                    Text(
                        "\(leg.minutes) min · \(leg.stopCount) stop\(leg.stopCount == 1 ? "" : "s") · get off at \(stopName(leg.alightingStopIndex) ?? "your stop")\(timeSuffix(leg.arrival))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(leg.title)
                        .font(.subheadline.weight(.semibold))
                    Text(walkSubtitle(leg))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture {
            // Tapping a ride row (or its badge) focuses that leg's live bus.
            if leg.kind == .ride {
                model.focusLeg(leg)
            }
        }
    }

    private func walkSubtitle(_ leg: TransitJourneyLeg) -> String {
        let state = model.walkingLegState(leg)
        if state == .loading {
            return "Finding walking route…"
        }
        if state == .unavailable {
            return "\(leg.minutes) min walk · walking route unavailable"
        }
        let resolved = model.resolvedWalkingRoutes[leg.id]
        if leg.title.hasPrefix("Transfer at") || leg.title.hasPrefix("Change at") {
            var parts = [leg.detail ?? "wait for the connection"]
            if let route = resolved, route.isDrawable, route.distanceMeters >= 20 {
                parts.append("\(distanceText(route.distanceMeters)) walk")
            }
            return parts.joined(separator: " · ")
        }
        if leg.minutes == 0 {
            return ""
        }
        var parts = ["\(leg.minutes) min walk"]
        if let route = resolved, route.isDrawable {
            parts.append(distanceText(route.distanceMeters))
            parts.append(state == .approximate ? "approx. connector" : "street route")
        } else if let detail = leg.detail {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }

    private func distanceText(_ meters: Double) -> String {
        if meters < 1_000 { return "\(Int(meters.rounded())) m" }
        return String(format: "%.1f km", meters / 1_000)
    }

    private func symbol(for leg: TransitJourneyLeg) -> String {
        if leg.kind == .walk {
            if leg.minutes == 0 { return "flag.checkered" }
            if leg.title.hasPrefix("Transfer at") || leg.title.hasPrefix("Change at") {
                return "clock.arrow.trianglehead.counterclockwise.rotate.90"
            }
            return "figure.walk"
        }
        switch leg.mode {
        case .metro: return "tram.fill.tunnel"
        case .rail: return "train.side.front.car"
        case .funicular: return "cablecar.fill"
        case .tram: return "tram.fill"
        case .trolleybus: return "bus.doubledecker.fill"
        default: return "bus.fill"
        }
    }

    private func iconColor(for leg: TransitJourneyLeg) -> Color {
        if leg.kind == .walk { return .secondary }
        return routeColor(for: leg.routeIndex)
    }

    private func routeBadge(_ leg: TransitJourneyLeg) -> some View {
        let color = routeColor(for: leg.routeIndex)
        let isFocused = model.focusedLegID == leg.id
        return Text(leg.routeShortName ?? "?")
            .font(.caption.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(color.opacity(isFocused ? 0.9 : 0), lineWidth: 1.5)
            )
    }

    private func stopName(_ index: Int?) -> String? {
        guard let index, let stop = model.store.stop(at: index) else { return nil }
        return stop.name
    }

    private func timeSuffix(_ date: Date?) -> String {
        guard let date else { return "" }
        return " · \(TransitJourneyRow.timeFormatter.string(from: date))"
    }

    private func routeColor(for routeIndex: Int?) -> Color {
        RouteColor.forRouteIndex(routeIndex, store: model.store)?.color ?? .accentColor
    }
}

// MARK: - Car / walk / bike card

struct RoutePlanCard: View {
    let plan: RoutePlan
    let mode: TravelMode
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: mode.symbol)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.12), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.durationText)
                        .font(.title3.weight(.bold))
                    Text("\(plan.distanceText)\(plan.isEstimate ? " · estimated for bike" : "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }

            if !plan.steps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(plan.steps.prefix(8)) { step in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: step.symbol)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 18)
                            Text(step.instruction)
                                .font(.caption)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            if step.distanceMeters > 5 {
                                Text(stepDistance(step.distanceMeters))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
    }

    private func stepDistance(_ meters: Double) -> String {
        meters < 1000
            ? "\(Int(meters.rounded())) m"
            : String(format: "%.1f km", meters / 1000)
    }
}

// MARK: - Two-line journey preview

#Preview("Two-line journey") {
    DirectionsView(model: .twoLinePreview())
}

private extension AppModel {
    /// Builds a deterministic two-bus itinerary from the bundled timetable so
    /// the preview shows two different route colours without any network call.
    @MainActor
    static func twoLinePreview() -> AppModel {
        let model = AppModel(preview: true)
        if let journey = model.makeTwoLinePreviewJourney() {
            model.transitJourneys = [journey]
            model.selectedJourney = journey
        }
        return model
    }

    func makeTwoLinePreviewJourney() -> TransitJourney? {
        var picks: [(routeIndex: Int, direction: RouteDirection)] = []
        for index in store.routes.indices where store.routes[index].mode.isRoadTransit {
            guard let direction = store.directions(for: index)
                .max(by: { $0.stopIndices.count < $1.stopIndices.count }),
                direction.stopIndices.count >= 6 else { continue }
            picks.append((index, direction))
            if picks.count == 2 { break }
        }
        guard picks.count == 2 else { return nil }

        func ride(pick: Int, board: Int, alight: Int, departure: Date) -> TransitJourneyLeg? {
            let pickData = picks[pick]
            guard let route = store.route(at: pickData.routeIndex),
                  pickData.direction.stopIndices.indices.contains(board),
                  pickData.direction.stopIndices.indices.contains(alight),
                  board < alight else { return nil }
            let boardIndex = pickData.direction.stopIndices[board]
            let alightIndex = pickData.direction.stopIndices[alight]
            let minutes = max(4, (alight - board) * 2)
            var coordinates = store.segmentShape(
                routeIndex: pickData.routeIndex,
                direction: pickData.direction.direction,
                fromStopIndex: boardIndex,
                toStopIndex: alightIndex
            )
            if coordinates.count < 2 {
                coordinates = [store.stop(at: boardIndex)?.coordinate, store.stop(at: alightIndex)?.coordinate]
                    .compactMap { $0 }
            }
            return .ride(
                id: "preview-ride-\(pickData.routeIndex)",
                routeIndex: pickData.routeIndex,
                direction: pickData.direction.direction,
                boardingStopIndex: boardIndex,
                alightingStopIndex: alightIndex,
                departure: departure,
                arrival: departure.addingTimeInterval(TimeInterval(minutes * 60)),
                minutes: minutes,
                stopCount: alight - board,
                routeShortName: route.shortName,
                headsign: pickData.direction.headsign,
                mode: route.mode,
                coordinates: coordinates
            )
        }

        let start = now
        let firstStops = picks[0].direction.stopIndices
        let secondStops = picks[1].direction.stopIndices
        let firstBoard = firstStops.count / 5
        let firstAlight = (firstStops.count * 3) / 5
        let secondBoard = secondStops.count / 5
        let secondAlight = (secondStops.count * 3) / 5

        guard let origin = userCoordinate ?? store.stop(at: firstStops[firstBoard])?.coordinate,
              let firstBoardCoordinate = store.stop(at: firstStops[firstBoard])?.coordinate,
              let firstAlightCoordinate = store.stop(at: firstStops[firstAlight])?.coordinate,
              let secondBoardCoordinate = store.stop(at: secondStops[secondBoard])?.coordinate,
              let secondAlightCoordinate = store.stop(at: secondStops[secondAlight])?.coordinate,
              let firstRide = ride(pick: 0, board: firstBoard, alight: firstAlight,
                                   departure: start.addingTimeInterval(5 * 60)),
              let secondRide = ride(pick: 1, board: secondBoard, alight: secondAlight,
                                    departure: start.addingTimeInterval(27 * 60)) else {
            return nil
        }

        let walkToFirst = TransitJourneyLeg.walk(
            id: "preview-walk-first",
            from: origin,
            to: firstBoardCoordinate,
            minutes: 4,
            title: "Walk to \(store.stop(at: firstStops[firstBoard])?.name ?? "the stop")"
        )
        let transfer = TransitJourneyLeg.walk(
            id: "preview-walk-transfer",
            from: firstAlightCoordinate,
            to: secondBoardCoordinate,
            minutes: 6,
            title: "Walk to \(store.stop(at: secondStops[secondBoard])?.name ?? "the next stop")"
        )
        let destinationCoordinate = CLLocationCoordinate2D(
            latitude: secondAlightCoordinate.latitude + 0.0015,
            longitude: secondAlightCoordinate.longitude + 0.0015
        )
        let finalWalk = TransitJourneyLeg.walk(
            id: "preview-walk-final",
            from: secondAlightCoordinate,
            to: destinationCoordinate,
            minutes: 3,
            title: "Walk to destination"
        )

        let arrival = secondRide.arrival ?? start.addingTimeInterval(40 * 60)
        let totalMinutes = max(1, Int((arrival.timeIntervalSince(start) / 60).rounded()))
        let secondRoute = store.route(at: picks[1].routeIndex)
        let secondStopName = store.stop(at: secondStops[secondBoard])?.name ?? "the stop"

        destinationPlace = RoutePlace.mapItem(
            name: "Preview destination",
            subtitle: "Two-line journey",
            coordinate: destinationCoordinate,
            nearestStopIndex: secondStops[secondAlight]
        )

        return TransitJourney(
            id: "preview-two-line",
            legs: [walkToFirst, firstRide, transfer, secondRide, finalWalk],
            departure: start,
            arrival: arrival,
            totalMinutes: totalMinutes,
            walkMinutes: 4 + 6 + 3,
            waitMinutes: 5,
            transferCount: 1,
            transfers: [(secondRoute?.shortName ?? "?", secondStopName)]
        )
    }
}
