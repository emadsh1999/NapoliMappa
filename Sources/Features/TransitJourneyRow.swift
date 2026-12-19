import SwiftUI

// MARK: - Transit journey row

struct TransitJourneyRow: View {
    @Bindable var model: AppModel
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
                    if journey.isFastest {
                        badge("Fastest", color: .green)
                    } else if RouteOptionOrder.isShownAsSuggested(journey, in: model.transitJourneys) {
                        badge("Suggested", color: .accentColor)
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
                HStack(spacing: 10) {
                    Button {
                        model.closeDirections()
                    } label: {
                        Label("Show on map", systemImage: "map")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)

                    if !model.isRiding, model.canFollowTrip {
                        Button {
                            model.startTrip()
                            model.closeDirections()
                        } label: {
                            Label("Start trip", systemImage: "location.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("route-start-trip")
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
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(journeyAccessibilityLabel)
        .accessibilityValue(isSelected ? Text("Selected") : Text(""))
        .accessibilityHint("Double-tap to see the step-by-step itinerary")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("route-option-\(journey.id)")
    }

    private var journeyAccessibilityLabel: String {
        let departure = Self.timeFormatter.string(from: journey.departure)
        let arrival = Self.timeFormatter.string(from: journey.arrival)
        let lines = journey.rideLegs.compactMap(\.routeShortName).joined(separator: ", ")
        let badges = [
            journey.isFastest ? "Fastest" : nil,
            !journey.isFastest && RouteOptionOrder.isShownAsSuggested(journey, in: model.transitJourneys)
                ? "Suggested"
                : nil
        ].compactMap { $0 }.joined(separator: ", ")
        return "\(departure) to \(arrival), \(journey.totalText), \(journey.walkMinutes) minute walk, \(journey.waitMinutes) minute wait, lines \(lines). \(badges)"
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
    @Bindable var model: AppModel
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
                        Text(headsignText(for: leg))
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

    private func headsignText(for leg: TransitJourneyLeg) -> String {
        guard let headsign = leg.headsign, !headsign.isEmpty else { return leg.title }
        return "toward \(headsign)"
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

