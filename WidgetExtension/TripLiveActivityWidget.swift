import ActivityKit
import WidgetKit
import SwiftUI

struct TripLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            TripLockScreenView(context: context)
                .activityBackgroundTint(Color(red: 0.05, green: 0.09, blue: 0.11))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TripLineBadge(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(context.state.phase.title)
                            .font(.caption.weight(.bold))
                        if context.state.phase == .waiting || context.state.phase == .walking {
                            Text("\(context.state.minutesToDeparture) min")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.message)
                        .font(.caption.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        Label(context.state.boardingStopName, systemImage: "arrow.up.circle.fill")
                            .lineLimit(1)
                        Image(systemName: "arrow.right")
                        Label(context.state.alightingStopName, systemImage: "arrow.down.circle.fill")
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if context.isStale {
                            Text("STALE")
                                .foregroundStyle(.orange)
                        } else if context.state.isRealtime {
                            Text("LIVE")
                                .foregroundStyle(.green)
                        }
                    }
                    .font(.caption2.weight(.semibold))
                }
            } compactLeading: {
                TripLineBadge(state: context.state)
            } compactTrailing: {
                Image(systemName: context.state.phase.symbol)
                    .foregroundStyle(TripActivityColor.color(context.state.lineColorHex))
            } minimal: {
                Image(systemName: context.state.phase.symbol)
                    .foregroundStyle(TripActivityColor.color(context.state.lineColorHex))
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
                Text(context.state.phase.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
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
                if context.isStale {
                    Text("STALE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                } else if context.state.isRealtime {
                    Circle()
                        .fill(.green)
                        .frame(width: 6, height: 6)
                    Text("LIVE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.green)
                }
                Text("Updated \(TripActivityTime.text(context.state.updatedAt))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
                if let stops = context.state.stopsRemaining, context.state.phase == .onBoard {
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
