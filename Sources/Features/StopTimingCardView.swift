import SwiftUI
import CoreLocation

/// Compact glass callout shown above a numbered bus-stop marker or a tram
/// station badge when the rider taps it. Presents the next departures for the
/// chosen line/direction at that stop. A tram station can serve several tram
/// lines, so the card offers a compact line chooser when more than one line
/// calls there. Refreshes only while visible (a `TimelineView` tick), never the
/// global one-second map tick.
struct StopTimingCardView: View {
    @Bindable var model: AppModel
    /// The stop/station and line options the card is timing.
    let target: StopTimingTarget
    /// Called when the card's own height may have changed (switching tram
    /// line changes the departure rows), so the map host can re-measure it.
    var onContentSizeChange: (() -> Void)?

    @State private var chosenRouteIndex: Int?

    private var store: TransitStore { model.store }
    private var isRiding: Bool { model.isRiding }
    private var isTram: Bool { target.isTram }

    private var activeOption: StopTimingOption? {
        if let chosenRouteIndex,
           let chosen = target.options.first(where: { $0.routeIndex == chosenRouteIndex }) {
            return chosen
        }
        return target.options.first
    }

    var body: some View {
        Group {
            if let option = activeOption,
               let stop = store.stop(at: option.stopIndex) {
                card(option: option, stop: stop)
            } else {
                EmptyView()
            }
        }
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: target) { oldTarget, newTarget in
            if oldTarget.stationIndex != newTarget.stationIndex {
                chosenRouteIndex = nil
            } else if let chosenRouteIndex,
                      !newTarget.options.contains(where: { $0.routeIndex == chosenRouteIndex }) {
                self.chosenRouteIndex = nil
            }
        }
    }

    @ViewBuilder
    private func card(option: StopTimingOption, stop: Stop) -> some View {
        let result = timedResult(option: option)

        VStack(alignment: .leading, spacing: 0) {
            // Pointer triangle aiming down at the marker.
            pointer
                .frame(width: 300, height: 14, alignment: .top)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    lineBadge(route: store.route(at: option.routeIndex))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.stopName.isEmpty ? stop.name : target.stopName)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                        Text(lineHeading(option: option))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button("Close") { model.dismissStopCard() }
                        .font(.caption.weight(.semibold))
                        .accessibilityLabel(String(localized: "Close stop timing card"))
                }

                if isTram, target.options.count > 1 {
                    lineChooser(current: option)
                }

                if isRiding,
                   let stopsToGo = stopsToGo(option: option) {
                    HStack(spacing: 4) {
                        Image(systemName: isTram ? "tram.fill" : "bus.fill")
                            .font(.caption2)
                        Text("\(stopsToGo) stops to go")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    .foregroundStyle(.green)
                }

                Divider()

                if result.isApproaching {
                    HStack(spacing: 6) {
                        Circle().fill(Color.green).frame(width: 7, height: 7)
                        Text(isTram ? "Tram approaching" : "Bus approaching")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                } else if result.noServiceToday {
                    Text("No service left today")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else {
                    TimelineView(.periodic(from: .now, by: 15)) { _ in
                        let fresh = StopTimingProvider.times(
                            store: store,
                            routeIndex: option.routeIndex,
                            direction: option.direction,
                            stopIndex: option.stopIndex,
                            now: Date(),
                            snapshot: model.realtimeSnapshot
                        )
                        ForEach(Array(fresh.rows.enumerated()), id: \.offset) { _, row in
                            StopTimingRowView(row: row)
                        }
                        if fresh.rows.isEmpty, !fresh.noServiceToday {
                            Text("No upcoming departures")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button("Board here") {
                        model.chooseStopFromTimingCard(
                            option: option,
                            stationIndex: target.stationIndex,
                            setDestination: false
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Set as destination") {
                        model.chooseStopFromTimingCard(
                            option: option,
                            stationIndex: target.stationIndex,
                            setDestination: true
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 6)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(stopTimingAccessibilityLabel(result: result, stop: stop, option: option))
        .glassBackground(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Pointer triangle aiming down at the marker.
    private var pointer: some View {
        GeometryReader { proxy in
            Path { path in
                let w = proxy.size.width
                let h = proxy.size.height
                path.move(to: CGPoint(x: w / 2 - 7, y: 0))
                path.addLine(to: CGPoint(x: w / 2, y: h))
                path.addLine(to: CGPoint(x: w / 2 + 7, y: 0))
                path.closeSubpath()
            }
            .fill(pointerFill)
        }
    }

    private var pointerFill: some ShapeStyle {
        Color(.systemBackground).opacity(0.92)
    }

    @ViewBuilder
    private func lineBadge(route: TransitRoute?) -> some View {
        ZStack {
            Circle()
                .fill((RouteColor.forRoute(route).color).opacity(0.18))
                .frame(width: 32, height: 32)
            Text(route?.shortName ?? "?")
                .font(.caption2.weight(.bold))
                .foregroundStyle(RouteColor.forRoute(route).color)
        }
    }

    /// Compact chips for the tram lines sharing one station.
    private func lineChooser(current: StopTimingOption) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(target.options) { candidate in
                    let route = store.route(at: candidate.routeIndex)
                    let color = RouteColor.forRoute(route).color
                    let selected = candidate.routeIndex == current.routeIndex
                    Button {
                        chosenRouteIndex = candidate.routeIndex
                        DispatchQueue.main.async { onContentSizeChange?() }
                    } label: {
                        Text(route?.shortName ?? "?")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(selected ? Color.white : color)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule().fill(selected ? color : color.opacity(0.14))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(route?.longName.isEmpty == false
                        ? (route?.longName ?? "")
                        : (route?.shortName ?? ""))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Line badge / direction text, e.g. "168 to Capodimonte" or "421 to ...".
    private func lineHeading(option: StopTimingOption) -> String {
        let name = store.route(at: option.routeIndex)?.shortName ?? "?"
        return "\(name) to \(option.headsign)"
    }

    /// Stops remaining from the followed vehicle/boarding to this stop, when a
    /// journey is active.
    private func stopsToGo(option: StopTimingOption) -> Int? {
        guard isRiding,
              let journey = model.selectedJourney,
              let leg = journey.rideLegs.first(where: {
                  $0.routeIndex == option.routeIndex && $0.direction == option.direction
              }),
              let boarding = leg.boardingStopIndex,
              let stopIndices = store.directions(for: option.routeIndex)
                .first(where: { $0.id == option.directionID })?.stopIndices,
              let boardingPos = stopIndices.firstIndex(of: boarding),
              let targetPos = stopIndices.firstIndex(of: option.stopIndex),
              targetPos >= boardingPos else { return nil }
        return targetPos - boardingPos
    }

    private func timedResult(option: StopTimingOption) -> StopTimingResult {
        StopTimingProvider.times(
            store: store,
            routeIndex: option.routeIndex,
            direction: option.direction,
            stopIndex: option.stopIndex,
            now: Date(),
            snapshot: model.realtimeSnapshot
        )
    }

    private func stopTimingAccessibilityLabel(
        result: StopTimingResult,
        stop: Stop,
        option: StopTimingOption
    ) -> String {
        let name = target.stopName.isEmpty ? stop.name : target.stopName
        var parts = [name, lineHeading(option: option)]
        if result.isApproaching {
            parts.append(String(localized: isTram ? "Tram approaching" : "Bus approaching"))
        }
        if result.noServiceToday { parts.append(String(localized: "No service left today")) }
        for row in result.rows {
            let tag = row.tag == .live ? String(localized: "Live") : String(localized: "Scheduled")
            parts.append(String(localized: "\(row.clockTime), in \(row.minutes) minutes, \(tag)"))
        }
        return parts.joined(separator: ". ")
    }
}

/// One departure row: minutes, clock time and a Live/Scheduled tag.
private struct StopTimingRowView: View {
    let row: StopTimingRow

    var body: some View {
        HStack(spacing: 6) {
            Text("\(row.minutes) min")
                .font(.caption.weight(.semibold))
                .foregroundStyle(row.tag == .live ? Color.green : .primary)
                .frame(width: 36, alignment: .leading)
            Text(row.clockTime)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(row.tag == .live ? "Live" : "Scheduled")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(row.tag == .live ? Color.green.opacity(0.15) : Color(.systemGray).opacity(0.15), in: Capsule())
                .foregroundStyle(row.tag == .live ? Color.green : .secondary)
        }
    }
}
