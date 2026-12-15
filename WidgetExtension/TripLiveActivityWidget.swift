import ActivityKit
import WidgetKit
import SwiftUI

struct TripLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            TripLockScreenView(context: context)
                .activityBackgroundTint(Color(red: 0.05, green: 0.09, blue: 0.11))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(TripActivityLink.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TripLineBadge(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(context.state.phase.title)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Text("Leg \(context.state.legIndex) of \(context.state.legCount)")
                            if context.state.phase.isWaiting || context.state.phase.isWalking {
                                Text("· \(context.state.minutesToDeparture) min")
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.message)
                        .font(.caption.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 6) {
                        Label(context.state.boardingStopName, systemImage: "arrow.up.circle.fill")
                            .lineLimit(1)
                        Image(systemName: "arrow.right")
                        Label(context.state.alightingStopName, systemImage: "arrow.down.circle.fill")
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let stops = context.state.stopsRemaining,
                           context.state.phase == .onBoard {
                            Text(stops == 0 ? "At your stop" : "\(stops) left")
                                .lineLimit(1)
                        }
                        TripStatusBadge(state: context.state, isStale: context.isStale)
                        Text(TripActivityTime.text(context.state.updatedAt))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .font(.caption2.weight(.semibold))
                }
            } compactLeading: {
                TripLineBadge(state: context.state)
            } compactTrailing: {
                TripPhaseSymbol(state: context.state, isStale: context.isStale, dotSize: 5)
            } minimal: {
                TripPhaseSymbol(state: context.state, isStale: context.isStale, dotSize: 4)
            }
            .keylineTint(TripActivityColor.color(context.state.lineColorHex))
        }
    }
}

private struct TripLockScreenView: View {
    let context: ActivityViewContext<TripActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                TripLineBadge(state: context.state)
                VStack(alignment: .leading, spacing: 1) {
                    Text(context.state.phase.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Leg \(context.state.legIndex) of \(context.state.legCount)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 4)
                Text("\(TripActivityTime.text(context.state.departure)) – \(TripActivityTime.text(context.state.arrival))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }

            Text(context.state.message)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(2)

            HStack(spacing: 6) {
                Label(context.state.boardingStopName, systemImage: "arrow.up.circle.fill")
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.white.opacity(0.5))
                Label(context.state.alightingStopName, systemImage: "arrow.down.circle.fill")
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.8))

            HStack(spacing: 6) {
                TripStatusBadge(state: context.state, isStale: context.isStale)
                Text("Updated \(TripActivityTime.text(context.state.updatedAt))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
                if let stops = context.state.stopsRemaining,
                   context.state.phase == .onBoard {
                    Text(stops == 0 ? "At your stop" : "\(stops) stop\(stops == 1 ? "" : "s") left")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
        }
        .padding(14)
    }
}

private struct TripLineBadge: View {
    let state: TripActivityAttributes.ContentState

    var body: some View {
        Text(state.routeShortName)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(TripActivityColor.color(state.lineColorHex), in: Capsule())
    }
}

private struct TripPhaseSymbol: View {
    let state: TripActivityAttributes.ContentState
    let isStale: Bool
    let dotSize: CGFloat

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: state.phase.symbol)
                .foregroundStyle(TripActivityColor.color(state.lineColorHex))
            Circle()
                .fill(statusColor)
                .frame(width: dotSize, height: dotSize)
                .offset(x: 2, y: -1)
        }
        .accessibilityLabel("\(state.phase.title), \(statusText), updated \(TripActivityTime.text(state.updatedAt))")
    }

    private var statusText: String {
        if isStale { return "stale" }
        return state.isRealtime ? "live" : "scheduled"
    }

    private var statusColor: Color {
        if isStale { return .orange }
        return state.isRealtime ? .green : .gray
    }
}

private struct TripStatusBadge: View {
    let state: TripActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if isStale {
                Label("STALE", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if state.isRealtime {
                HStack(spacing: 4) {
                    Circle()
                        .fill(.green)
                        .frame(width: 6, height: 6)
                    Text("LIVE")
                        .foregroundStyle(.green)
                }
            } else {
                Label("SCHEDULED", systemImage: "clock")
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .font(.caption2.weight(.bold))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private enum TripActivityColor {
    static func color(_ hex: String?) -> Color {
        guard let hex else { return .green }
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return .green }
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        // Many ANM bus routes publish white. A white pill with white text is
        // unreadable on the lock screen, so use the app's route-green fallback.
        if red + green + blue > 2.4 {
            return Color(red: 0.02, green: 0.45, blue: 0.28)
        }
        return Color(red: red, green: green, blue: blue)
    }
}

private enum TripActivityTime {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func text(_ date: Date) -> String {
        formatter.string(from: date)
    }
}
