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
                    if journey.isWalkOnly {
                        badge("Walk only", color: .accentColor)
                    } else if journey.isFastest {
                        badge("Fastest", color: .green)
                    } else if RouteOptionOrder.isShownAsSuggested(journey, in: model.transitJourneys) {
                        badge("Suggested", color: .accentColor)
                    }
                }
            }

            if !journey.isWalkOnly {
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
            }

            HStack(spacing: 8) {
                Label("\(journey.walkMinutes) min walk", systemImage: "figure.walk")
                if !journey.isWalkOnly {
                    Label("\(journey.waitMinutes) min wait", systemImage: "clock")
                }
                if journey.isLongWalk, !journey.isWalkOnly {
                    badge("Long walk", color: .orange)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)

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
        let lines = journey.isWalkOnly
            ? String(localized: "Walk only")
            : journey.rideLegs.compactMap(\.routeShortName).joined(separator: ", ")
        var badges: [String] = []
        if journey.isWalkOnly {
            badges.append(String(localized: "Walk only"))
        } else {
            if journey.isFastest {
                badges.append(String(localized: "Fastest"))
            } else if RouteOptionOrder.isShownAsSuggested(journey, in: model.transitJourneys) {
                badges.append(String(localized: "Suggested"))
            }
            if journey.isLongWalk {
                badges.append(String(localized: "Long walk"))
            }
        }
        let walkText = TransitItinerary.walkHeadlineText(for: journey.legs.first(where: { $0.kind == .walk }))
            ?? "\(journey.walkMinutes) minute walk"
        let waitText = journey.isWalkOnly ? "" : ", \(journey.waitMinutes) minute wait"
        return "\(departure) to \(arrival), \(journey.totalText), \(walkText)\(waitText), lines \(lines). \(badges.joined(separator: ", "))"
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

    private func badge(_ text: LocalizedStringKey, color: Color) -> some View {
        Text(text)
            .textCase(.uppercase)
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
        if leg.kind == .ride {
            legRowContent(leg)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text("Track this line"))
                .accessibilityAction { model.focusLeg(leg) }
        } else {
            legRowContent(leg)
        }
    }

    private func legRowContent(_ leg: TransitJourneyLeg) -> some View {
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
                    walkDetail(leg)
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

    /// Headline of a walking leg, e.g. “Walk 7 min to Municipio” or
    /// “Walk 3 min to Garibaldi”. Transfer waits keep their own title.
    static func walkHeadlineText(for leg: TransitJourneyLeg?) -> String? {
        guard let leg, leg.kind == .walk else { return nil }
        if leg.isTransferWait { return leg.title }
        guard leg.minutes > 0,
              let target = leg.walkTargetName,
              !target.isEmpty else { return leg.title }
        return String(format: String(localized: "Walk %lld min to %@"), leg.minutes, target)
    }

    @ViewBuilder
    private func walkDetail(_ leg: TransitJourneyLeg) -> some View {
        let headline = Self.walkHeadlineText(for: leg) ?? leg.title
        Text(headline)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
        let subtitle = walkSubtitle(leg)
        if !subtitle.isEmpty {
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(walkSubtitleIsApproximate(leg) ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let route = resolvedRoute(leg), !route.isApproximate, !route.steps.isEmpty {
            walkSteps(route.steps)
        }
    }

    private func walkSteps(_ steps: [WalkingStep]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: step.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    Text(step.instruction)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if step.distanceMeters >= 5 {
                        Text(distanceText(step.distanceMeters))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    private func resolvedRoute(_ leg: TransitJourneyLeg) -> WalkingRoute? {
        guard let route = model.resolvedWalkingRoutes[leg.id], route.isDrawable else { return nil }
        return route
    }

    private func walkSubtitleIsApproximate(_ leg: TransitJourneyLeg) -> Bool {
        guard !leg.isTransferWait,
              let route = resolvedRoute(leg) else { return false }
        return route.isApproximate
    }

    private func walkSubtitle(_ leg: TransitJourneyLeg) -> String {
        let state = model.walkingLegState(leg)
        if leg.isTransferWait {
            var parts: [String] = []
            if let detail = leg.detail, !detail.isEmpty {
                parts.append(detail)
            }
            if let route = resolvedRoute(leg), route.distanceMeters >= 20 {
                parts.append(String(format: String(localized: "%@ walk"), distanceText(route.distanceMeters)))
            }
            return parts.joined(separator: " · ")
        }
        if state == .loading {
            return String(localized: "Finding walking route…")
        }
        if state == .unavailable {
            return String(localized: "Walking route unavailable")
        }
        if let route = resolvedRoute(leg) {
            let kind = route.isApproximate
                ? String(localized: "Approximate walking route")
                : String(localized: "Street route")
            return "\(distanceText(route.distanceMeters)) · \(kind)"
        }
        if leg.minutes == 0 { return "" }
        return leg.detail ?? ""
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



private extension TransitJourneyLeg {
    /// A walking transfer between two rides (or a same-stop change) is a wait
    /// with an optional short walk, not an access or egress leg.
    var isTransferWait: Bool {
        kind == .walk && (title.hasPrefix("Transfer at") || title.hasPrefix("Change at"))
    }
}
