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
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let destination = model.destinationPlace {
                HStack {
                    Text("Directions")
                        .font(.headline)
                    Spacer(minLength: 8)
                    Button("Close") { model.closeDirections() }
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Close directions")
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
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
            .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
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
