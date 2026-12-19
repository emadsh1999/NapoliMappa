import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock Screen + Dynamic Island presentation of a followed trip.
///
/// The activity is a glanceable navigation card: one plain current
/// instruction, the next step as a quieter second line, a big self-updating
/// countdown (`Text(timerInterval:)` so no per-second pushes are needed), a
/// thin whole-trip progress bar and an interactive **End trip** button backed
/// by `LiveActivityIntent`. Every label uses Dynamic Type semantic fonts, and
/// the Lock Screen view adapts to light/dark plus reduced luminance.
struct TripLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            TripLockScreenView(state: context.state, isStale: context.isStale)
                .widgetURL(TripActivityLink.url)
        } dynamicIsland: { context in
            let state = context.state
            let isStale = context.isStale
            let palette = TripActivityPalette.dynamicIsland
            let lineColor = TripActivityColor.color(state.lineColorHex, scheme: .dark)
            let badgeColor = TripActivityColor.badgeColor(state.lineColorHex)
            let badgeText = TripActivityColor.textColor(on: state.lineColorHex)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Image(systemName: state.symbolName)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(lineColor)
                        TripLineBadge(state: state, lineColor: badgeColor, textColor: badgeText)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TripIslandCountdown(state: state, palette: palette)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 1) {
                        Text(state.message)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        if let next = state.nextStepText {
                            Text(next)
                                .font(.caption2)
                                .foregroundStyle(palette.secondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        TripProgressBar(state: state, lineColor: lineColor, palette: palette)
                            .frame(height: 4)
                        HStack(spacing: 6) {
                            TripStopsLabel(state: state, palette: palette)
                            Spacer(minLength: 4)
                            if let stops = state.stopsRemaining, state.phase == .onBoard {
                                Text(TripActivityCopy.stopsRemaining(stops))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.secondary)
                                    .lineLimit(1)
                            }
                            TripStatusBadge(state: state, isStale: isStale, palette: palette)
                            TripEndButton(palette: palette)
                        }
                    }
                }
            } compactLeading: {
                TripLineBadge(
                    state: state,
                    lineColor: badgeColor,
                    textColor: badgeText,
                    showsModeSymbol: true
                )
            } compactTrailing: {
                TripCompactTrailing(state: state, isStale: isStale, lineColor: lineColor)
            } minimal: {
                TripMinimalView(state: state, isStale: isStale, lineColor: lineColor)
            }
            .keylineTint(lineColor)
        }
    }
}

// MARK: - Lock Screen

private struct TripLockScreenView: View {
    let state: TripActivityAttributes.ContentState
    let isStale: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let palette = TripActivityPalette.lockScreen(colorScheme)
        let lineColor = TripActivityColor.color(state.lineColorHex, scheme: colorScheme)
        let badgeColor = TripActivityColor.badgeColor(state.lineColorHex)
        let badgeText = TripActivityColor.textColor(on: state.lineColorHex)

        VStack(alignment: .leading, spacing: 6) {
            header(
                palette: palette,
                lineColor: lineColor,
                badgeColor: badgeColor,
                badgeText: badgeText
            )

            Text(state.message)
                .font(.headline.weight(.semibold))
                .foregroundStyle(palette.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.82)
                .fixedSize(horizontal: false, vertical: true)

            if let next = state.nextStepText {
                Text(next)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    TripCountdownView(state: state, palette: palette)
                    TripProgressView(state: state, lineColor: lineColor, palette: palette)
                }
                .padding(.top, 1)
            } else {
                HStack(alignment: .center, spacing: 10) {
                    TripCountdownView(state: state, palette: palette)
                    Spacer(minLength: 4)
                    TripProgressView(state: state, lineColor: lineColor, palette: palette)
                        .frame(maxWidth: 136)
                }
                .padding(.top, 1)
            }

            HStack(spacing: 8) {
                TripStopsLabel(state: state, palette: palette)
                Spacer(minLength: 4)
                TripEndButton(palette: palette)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(luminanceReduced ? 0.88 : 1)
        .activityBackgroundTint(palette.background)
        .activitySystemActionForegroundColor(palette.primary)
    }

    private func header(
        palette: TripActivityPalette,
        lineColor: Color,
        badgeColor: Color,
        badgeText: Color
    ) -> some View {
        HStack(spacing: 7) {
            Image(systemName: state.symbolName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(lineColor)
                .frame(width: 26, height: 26)
                .background(
                    lineColor.opacity(0.16),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .accessibilityHidden(true)

            TripLineBadge(
                state: state,
                lineColor: badgeColor,
                textColor: badgeText
            )

            VStack(alignment: .leading, spacing: 0) {
                Text(state.phase.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(String(format: String(localized: "Leg %lld of %lld"), state.legIndex, state.legCount))
                    .font(.caption2)
                    .foregroundStyle(palette.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 1) {
                TripStatusBadge(state: state, isStale: isStale, palette: palette)
                if !luminanceReduced {
                    Text(String(format: String(localized: "Updated %@"), TripActivityTime.text(state.updatedAt)))
                        .font(.caption2)
                        .foregroundStyle(palette.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Dynamic Island

private struct TripIslandCountdown: View {
    let state: TripActivityAttributes.ContentState
    let palette: TripActivityPalette

    var body: some View {
        if state.phase == .arrived {
            Image(systemName: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(palette.positive)
                .accessibilityLabel(Text("Arrived"))
        } else {
            VStack(alignment: .trailing, spacing: 0) {
                Text(TripActivityCopy.countdownCaption(for: state.phase))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                Text(timerInterval: TripActivityTime.countdownRange(for: state), countsDown: true)
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }
}

private struct TripCompactTrailing: View {
    let state: TripActivityAttributes.ContentState
    let isStale: Bool
    let lineColor: Color

    var body: some View {
        if #available(iOS 27.0, *) {
            LimitedWidthCompactTrailing(state: state, isStale: isStale, lineColor: lineColor)
        } else {
            content(allowsTimer: true)
        }
    }

    @ViewBuilder
    private func content(allowsTimer: Bool) -> some View {
        if isStale {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityLabel(Text("STALE"))
        } else if state.phase == .arrived {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(TripActivityPalette.dynamicIsland.positive)
                .accessibilityLabel(Text("Arrived"))
        } else if allowsTimer {
            Text(timerInterval: TripActivityTime.countdownRange(for: state), countsDown: true)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: 56, alignment: .trailing)
        } else {
            Image(systemName: state.symbolName)
                .foregroundStyle(lineColor)
                .accessibilityLabel(Text(state.phase.title))
        }
    }
}

@available(iOS 27.0, *)
private struct LimitedWidthCompactTrailing: View {
    @Environment(\.isDynamicIslandLimitedInWidth) private var limitedInWidth
    let state: TripActivityAttributes.ContentState
    let isStale: Bool
    let lineColor: Color

    var body: some View {
        if limitedInWidth {
            if isStale {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityLabel(Text("STALE"))
            } else if state.phase == .arrived {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(TripActivityPalette.dynamicIsland.positive)
                    .accessibilityLabel(Text("Arrived"))
            } else {
                Image(systemName: state.symbolName)
                    .foregroundStyle(lineColor)
                    .accessibilityLabel(Text(state.phase.title))
            }
        } else {
            Text(timerInterval: TripActivityTime.countdownRange(for: state), countsDown: true)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityLabel(Text(TripActivityCopy.countdownCaption(for: state.phase)))
        }
    }
}

private struct TripMinimalView: View {
    let state: TripActivityAttributes.ContentState
    let isStale: Bool
    let lineColor: Color

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: state.symbolName)
                .foregroundStyle(lineColor)
            Circle()
                .fill(TripActivityCopy.statusColor(state: state, isStale: isStale))
                .frame(width: 5, height: 5)
                .offset(x: 2, y: -1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(TripActivityCopy.statusAccessibilityLabel(state: state, isStale: isStale)))
    }
}

// MARK: - Shared components

private struct TripLineBadge: View {
    let state: TripActivityAttributes.ContentState
    let lineColor: Color
    let textColor: Color
    var showsModeSymbol = false

    var body: some View {
        HStack(spacing: 3) {
            if showsModeSymbol {
                Image(systemName: state.symbolName)
                    .font(.caption2.weight(.bold))
            }
            Text(state.routeShortName)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(lineColor, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(format: String(localized: "Line %@"), state.routeShortName)))
    }
}

private struct TripCountdownView: View {
    let state: TripActivityAttributes.ContentState
    let palette: TripActivityPalette

    var body: some View {
        if state.phase == .arrived {
            Label {
                Text("Arrived")
                    .font(.headline.weight(.bold))
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            .foregroundStyle(palette.positive)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(TripActivityCopy.countdownCaption(for: state.phase))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                Text(timerInterval: TripActivityTime.countdownRange(for: state), countsDown: true)
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(TripActivityCopy.countdownCaption(for: state.phase)))
        }
    }
}

private struct TripProgressView: View {
    let state: TripActivityAttributes.ContentState
    let lineColor: Color
    let palette: TripActivityPalette

    var body: some View {
        let percent = Int((state.progressFraction * 100).rounded())
        VStack(alignment: .trailing, spacing: 3) {
            TripProgressBar(state: state, lineColor: lineColor, palette: palette)
                .frame(height: 4)
            Text(verbatim: "\(percent)%")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(palette.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Trip progress"))
        .accessibilityValue(Text(verbatim: "\(percent)%"))
    }
}

private struct TripProgressBar: View {
    let state: TripActivityAttributes.ContentState
    let lineColor: Color
    let palette: TripActivityPalette

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.track)
                Capsule()
                    .fill(lineColor)
                    .frame(width: max(0, proxy.size.width * state.progressFraction))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct TripStopsLabel: View {
    let state: TripActivityAttributes.ContentState
    let palette: TripActivityPalette

    var body: some View {
        HStack(spacing: 4) {
            Label(state.boardingStopName, systemImage: "arrow.up.circle.fill")
                .lineLimit(1)
            Image(systemName: "arrow.right")
                .foregroundStyle(palette.tertiary)
            Label(state.alightingStopName, systemImage: "arrow.down.circle.fill")
                .lineLimit(1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(palette.secondary)
        .minimumScaleFactor(0.75)
    }
}

private struct TripStatusBadge: View {
    let state: TripActivityAttributes.ContentState
    let isStale: Bool
    let palette: TripActivityPalette

    var body: some View {
        Group {
            if isStale {
                Label("STALE", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(palette.warning)
            } else if state.isRealtime {
                HStack(spacing: 4) {
                    Circle()
                        .fill(palette.positive)
                        .frame(width: 6, height: 6)
                    Text("LIVE")
                        .foregroundStyle(palette.positive)
                }
            } else {
                Label("SCHEDULED", systemImage: "clock")
                    .foregroundStyle(palette.secondary)
            }
        }
        .font(.caption2.weight(.bold))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private struct TripEndButton: View {
    let palette: TripActivityPalette

    var body: some View {
        Button(intent: EndTripIntent()) {
            Label {
                Text("End trip")
            } icon: {
                Image(systemName: "xmark.circle.fill")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.destructive)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(palette.controlBackground, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("End trip"))
    }
}

// MARK: - Palette, colours, copy and time helpers

private struct TripActivityPalette {
    let background: Color
    let primary: Color
    let secondary: Color
    let tertiary: Color
    let track: Color
    let controlBackground: Color
    let positive: Color
    let warning: Color
    let destructive: Color

    static func lockScreen(_ scheme: ColorScheme) -> TripActivityPalette {
        if scheme == .dark {
            return TripActivityPalette(
                background: Color(red: 0.05, green: 0.09, blue: 0.11),
                primary: .white,
                secondary: .white.opacity(0.68),
                tertiary: .white.opacity(0.5),
                track: .white.opacity(0.2),
                controlBackground: .white.opacity(0.13),
                positive: Color(red: 0.22, green: 0.88, blue: 0.52),
                warning: Color(red: 1.0, green: 0.68, blue: 0.2),
                destructive: Color(red: 1.0, green: 0.46, blue: 0.42)
            )
        }
        return TripActivityPalette(
            background: Color(red: 0.965, green: 0.97, blue: 0.955),
            primary: Color(red: 0.07, green: 0.09, blue: 0.1),
            secondary: Color(red: 0.07, green: 0.09, blue: 0.1).opacity(0.64),
            tertiary: Color(red: 0.07, green: 0.09, blue: 0.1).opacity(0.48),
            track: Color(red: 0.07, green: 0.09, blue: 0.1).opacity(0.14),
            controlBackground: Color(red: 0.07, green: 0.09, blue: 0.1).opacity(0.08),
            positive: Color(red: 0.0, green: 0.47, blue: 0.25),
            warning: Color(red: 0.72, green: 0.38, blue: 0.0),
            destructive: Color(red: 0.76, green: 0.12, blue: 0.12)
        )
    }

    static let dynamicIsland = TripActivityPalette(
        background: .black,
        primary: .white,
        secondary: .white.opacity(0.68),
        tertiary: .white.opacity(0.5),
        track: .white.opacity(0.22),
        controlBackground: .white.opacity(0.13),
        positive: Color(red: 0.22, green: 0.88, blue: 0.52),
        warning: Color(red: 1.0, green: 0.68, blue: 0.2),
        destructive: Color(red: 1.0, green: 0.46, blue: 0.42)
    )
}

private enum TripActivityColor {
    private struct RGB {
        let red: Double
        let green: Double
        let blue: Double
    }

    private static let routeGreen = RGB(red: 0.02, green: 0.45, blue: 0.28)

    private static func parse(_ hex: String?) -> RGB? {
        guard let hex else { return nil }
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        return RGB(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    private static func luminance(_ rgb: RGB) -> Double {
        0.2126 * rgb.red + 0.7152 * rgb.green + 0.0722 * rgb.blue
    }

    /// Raw line colour for the filled line badge, falling back to route green
    /// only when the colour is missing or too close to white to read.
    private static func badge(_ hex: String?) -> RGB {
        guard let parsed = parse(hex), luminance(parsed) <= 0.92 else {
            return routeGreen
        }
        return parsed
    }

    private static func resolved(_ hex: String?, scheme: ColorScheme) -> RGB {
        let parsed = badge(hex)
        // Keep a readable keyline/progress colour on a light Lock Screen card
        // by darkening very bright hues (for example yellow lines) while
        // keeping their hue.
        if scheme == .light, luminance(parsed) > 0.52 {
            return RGB(
                red: parsed.red * 0.62,
                green: parsed.green * 0.62,
                blue: parsed.blue * 0.62
            )
        }
        return parsed
    }

    static func color(_ hex: String?, scheme: ColorScheme) -> Color {
        let rgb = resolved(hex, scheme: scheme)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    static func badgeColor(_ hex: String?) -> Color {
        let rgb = badge(hex)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// Badge text uses black on bright/yellow lines and white on dark ones so
    /// the line number always has strong contrast against the raw line hue.
    static func textColor(on hex: String?) -> Color {
        luminance(badge(hex)) > 0.55 ? .black : .white
    }
}

private enum TripActivityCopy {
    static func countdownCaption(for phase: TripPhase) -> String {
        if phase == .arrived { return String(localized: "Arrived") }
        return phase.countsDownToArrival
            ? String(localized: "Arrives in")
            : String(localized: "Departs in")
    }

    static func stopsRemaining(_ stops: Int) -> String {
        if stops <= 0 { return String(localized: "At your stop") }
        if stops == 1 { return String(localized: "1 stop left") }
        return String(format: String(localized: "%lld stops left"), stops)
    }

    static func statusColor(
        state: TripActivityAttributes.ContentState,
        isStale: Bool
    ) -> Color {
        if isStale { return TripActivityPalette.dynamicIsland.warning }
        return state.isRealtime
            ? TripActivityPalette.dynamicIsland.positive
            : .white.opacity(0.55)
    }

    static func statusAccessibilityLabel(
        state: TripActivityAttributes.ContentState,
        isStale: Bool
    ) -> String {
        let status: String
        if isStale {
            status = String(localized: "STALE")
        } else if state.isRealtime {
            status = String(localized: "LIVE")
        } else {
            status = String(localized: "SCHEDULED")
        }
        return "\(state.phase.title), \(status), \(String(format: String(localized: "Updated %@"), TripActivityTime.text(state.updatedAt)))"
    }
}

private enum TripActivityTime {
    static func countdownRange(
        for state: TripActivityAttributes.ContentState
    ) -> ClosedRange<Date> {
        let upper = max(state.countdown ?? state.arrival, state.updatedAt)
        return state.updatedAt...upper
    }

    static func text(_ date: Date) -> String {
        formatter.string(from: date)
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

// MARK: - Previews

private enum TripActivityPreviewData {
    static let attributes = TripActivityAttributes(
        journeyID: "preview-trip",
        originName: "Your location",
        destinationName: "Museo Archeologico Nazionale"
    )

    private static let base = Date(timeIntervalSince1970: 1_797_240_000)

    private static func state(
        phase: TripPhase,
        message: String,
        next: String?,
        progress: Double,
        countdown: Date?,
        symbol: String,
        route: String = "L1",
        color: String = "0066B3",
        stopsRemaining: Int? = nil,
        isRealtime: Bool = true
    ) -> TripActivityAttributes.ContentState {
        TripActivityAttributes.ContentState(
            phase: phase,
            routeShortName: route,
            headsign: "Museo Archeologico Nazionale",
            lineColorHex: color,
            boardingStopName: "Toledo",
            alightingStopName: "Museo",
            departure: base.addingTimeInterval(8 * 60),
            arrival: base.addingTimeInterval(28 * 60),
            updatedAt: base,
            minutesToDeparture: 8,
            stopsAway: nil,
            stopsRemaining: stopsRemaining,
            isRealtime: isRealtime,
            message: message,
            legIndex: 1,
            legCount: 1,
            nextStep: next,
            progress: progress,
            countdown: countdown,
            modeSymbol: symbol
        )
    }

    static let walking = state(
        phase: .walkingToStop,
        message: "Walk 5 min to Toledo",
        next: "Board line L1 at Toledo, 08:08 (8 min)",
        progress: 0.06,
        countdown: base.addingTimeInterval(8 * 60),
        symbol: "figure.walk"
    )

    static let waiting = state(
        phase: .waitingAtStop,
        message: "Board line L1 at Toledo, 08:08 (8 min)",
        next: "Stay on for 6 stops",
        progress: 0.12,
        countdown: base.addingTimeInterval(8 * 60),
        symbol: "clock.fill"
    )

    static let onBoard = state(
        phase: .onBoard,
        message: "Stay on for 4 stops",
        next: "Get off at Museo, then walk 3 min to Destinazione",
        progress: 0.55,
        countdown: base.addingTimeInterval(28 * 60),
        symbol: "bus.fill",
        stopsRemaining: 4
    )

    static let transfer = state(
        phase: .transferWalk,
        message: "Transfer: walk 3 min to Garibaldi",
        next: "Board line L2 at Garibaldi, 08:35 (4 min)",
        progress: 0.64,
        countdown: base.addingTimeInterval(12 * 60),
        symbol: "figure.walk",
        route: "L2",
        color: "F2A900"
    )

    static let finalWalk = state(
        phase: .finalWalk,
        message: "Walk 3 min to Museo Archeologico Nazionale",
        next: "You have arrived",
        progress: 0.9,
        countdown: base.addingTimeInterval(3 * 60),
        symbol: "figure.walk.circle.fill"
    )

    static let arrived = state(
        phase: .arrived,
        message: "You have arrived",
        next: "at Museo Archeologico Nazionale",
        progress: 1,
        countdown: nil,
        symbol: "checkmark.circle.fill",
        stopsRemaining: 0
    )
}

private struct TripLockScreenPreview: View {
    let state: TripActivityAttributes.ContentState
    let scheme: ColorScheme
    var luminanceReduced = false

    var body: some View {
        let palette = TripActivityPalette.lockScreen(scheme)
        TripLockScreenView(state: state, isStale: false)
            .padding(14)
            .frame(width: 360)
            .background(palette.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, scheme)
            .environment(\.isLuminanceReduced, luminanceReduced)
    }
}

#Preview("Walking – Light") {
    TripLockScreenPreview(state: TripActivityPreviewData.walking, scheme: .light)
}
#Preview("Walking – Dark") {
    TripLockScreenPreview(state: TripActivityPreviewData.walking, scheme: .dark)
}
#Preview("Waiting – Light") {
    TripLockScreenPreview(state: TripActivityPreviewData.waiting, scheme: .light)
}
#Preview("Waiting – Dark") {
    TripLockScreenPreview(state: TripActivityPreviewData.waiting, scheme: .dark)
}
#Preview("On board – Light") {
    TripLockScreenPreview(state: TripActivityPreviewData.onBoard, scheme: .light)
}
#Preview("On board – Dark") {
    TripLockScreenPreview(state: TripActivityPreviewData.onBoard, scheme: .dark)
}
#Preview("Transfer – Light") {
    TripLockScreenPreview(state: TripActivityPreviewData.transfer, scheme: .light)
}
#Preview("Transfer – Dark") {
    TripLockScreenPreview(state: TripActivityPreviewData.transfer, scheme: .dark)
}
#Preview("Arriving – Light") {
    TripLockScreenPreview(state: TripActivityPreviewData.finalWalk, scheme: .light)
}
#Preview("Arriving – Dark") {
    TripLockScreenPreview(state: TripActivityPreviewData.finalWalk, scheme: .dark)
}
#Preview("Arrived – Light") {
    TripLockScreenPreview(state: TripActivityPreviewData.arrived, scheme: .light)
}
#Preview("Arrived – Dark") {
    TripLockScreenPreview(state: TripActivityPreviewData.arrived, scheme: .dark)
}
#Preview("On board – Always-On") {
    TripLockScreenPreview(
        state: TripActivityPreviewData.onBoard,
        scheme: .dark,
        luminanceReduced: true
    )
}

#Preview("Lock Screen Activity", as: .content, using: TripActivityPreviewData.attributes) {
    TripLiveActivityWidget()
} contentStates: {
    TripActivityPreviewData.walking
    TripActivityPreviewData.waiting
    TripActivityPreviewData.onBoard
    TripActivityPreviewData.transfer
    TripActivityPreviewData.finalWalk
    TripActivityPreviewData.arrived
}

#Preview("Dynamic Island Expanded", as: .dynamicIsland(.expanded), using: TripActivityPreviewData.attributes) {
    TripLiveActivityWidget()
} contentStates: {
    TripActivityPreviewData.walking
    TripActivityPreviewData.waiting
    TripActivityPreviewData.onBoard
    TripActivityPreviewData.transfer
    TripActivityPreviewData.finalWalk
    TripActivityPreviewData.arrived
}

#Preview("Dynamic Island Compact", as: .dynamicIsland(.compact), using: TripActivityPreviewData.attributes) {
    TripLiveActivityWidget()
} contentStates: {
    TripActivityPreviewData.walking
    TripActivityPreviewData.waiting
    TripActivityPreviewData.onBoard
    TripActivityPreviewData.transfer
    TripActivityPreviewData.finalWalk
    TripActivityPreviewData.arrived
}

#Preview("Dynamic Island Minimal", as: .dynamicIsland(.minimal), using: TripActivityPreviewData.attributes) {
    TripLiveActivityWidget()
} contentStates: {
    TripActivityPreviewData.walking
    TripActivityPreviewData.waiting
    TripActivityPreviewData.onBoard
    TripActivityPreviewData.transfer
    TripActivityPreviewData.finalWalk
    TripActivityPreviewData.arrived
}
