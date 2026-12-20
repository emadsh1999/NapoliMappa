import SwiftUI
import CoreLocation

/// Compact glass callout shown above a numbered bus-stop marker when the rider
/// taps it. Presents the next departures for the chosen line/direction at that
/// stop. Refreshes only while visible (a `TimelineView` tick), never the
/// global one-second map tick.
struct StopTimingCardView: View {
    @Bindable var model: AppModel
    /// The stop the rider tapped.
    let stopIndex: Int

    private var routeIndex: Int? { model.selectedRouteIndex }
    private var direction: RouteDirection? { model.selectedDirection }
    private var store: TransitStore { model.store }
    private var stop: Stop? { store.stop(at: stopIndex) }

    /// Line badge / direction text, e.g. "168 to Capodimonte".
    private var lineHeading: String {
        guard let route = routeIndex.flatMap({ store.route(at: $0) }),
              let direction = direction else { return "" }
        return "\(route.shortName) to \(direction.headsign)"
    }

    private var isRiding: Bool { model.isRiding }

    var body: some View {
        Group {
            if let stop, let routeIndex, let direction = direction {
                card(stop: stop, routeIndex: routeIndex, direction: direction)
            } else {
                EmptyView()
            }
        }
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func card(stop: Stop, routeIndex: Int, direction: RouteDirection) -> some View {
        let result = timedResult(routeIndex: routeIndex, direction: direction, stopIndex: stopIndex)

        VStack(alignment: .leading, spacing: 0) {
            // Pointer triangle aiming down at the marker.
            pointer
                .frame(width: 300, height: 14, alignment: .top)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    lineBadge(route: store.route(at: routeIndex))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stop.name)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                        Text(lineHeading)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button("Close") { model.dismissStopCard() }
                        .font(.caption.weight(.semibold))
                        .accessibilityLabel(String(localized: "Close stop timing card"))
                }

                if isRiding,
                   let stopsToGo = stopsToGo(routeIndex: routeIndex, direction: direction, stopIndex: stopIndex) {
                    HStack(spacing: 4) {
                        Image(systemName: "bus.fill")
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
                        Text("Bus approaching")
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
                            routeIndex: routeIndex,
                            direction: direction.direction,
                            stopIndex: stopIndex,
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
                        model.selectedStopIndex = stopIndex
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Set as destination") {
                        model.selectedStopIndex = stopIndex
                        model.trackedDestinationIndex = stopIndex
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
        .accessibilityLabel(stopTimingAccessibilityLabel(result: result, stop: stop, direction: direction))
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

    /// Stops remaining from the followed vehicle/boarding to this stop, when a
    /// journey is active.
    private func stopsToGo(routeIndex: Int, direction: RouteDirection, stopIndex: Int) -> Int? {
        guard isRiding,
              let journey = model.selectedJourney,
              let leg = journey.rideLegs.first(where: { $0.routeIndex == routeIndex && $0.direction == direction.direction }),
              let boarding = leg.boardingStopIndex,
              let stopIndices = model.selectedDirection?.stopIndices,
              let boardingPos = stopIndices.firstIndex(of: boarding),
              let targetPos = stopIndices.firstIndex(of: stopIndex),
              targetPos >= boardingPos else { return nil }
        return targetPos - boardingPos
    }

    private func timedResult(routeIndex: Int, direction: RouteDirection, stopIndex: Int) -> StopTimingResult {
        StopTimingProvider.times(
            store: store,
            routeIndex: routeIndex,
            direction: direction.direction,
            stopIndex: stopIndex,
            now: Date(),
            snapshot: model.realtimeSnapshot
        )
    }

    private func stopTimingAccessibilityLabel(result: StopTimingResult, stop: Stop, direction: RouteDirection) -> String {
        var parts = [stop.name, lineHeading]
        if result.isApproaching { parts.append(String(localized: "Bus approaching")) }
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
