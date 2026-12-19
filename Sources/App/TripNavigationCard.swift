import SwiftUI

/// The compact, glanceable card shown while a trip is being navigated.
///
/// Every word comes from the pure `TripNavigator` through
/// `AppModel.navigationInstruction`; this view only lays it out. The current
/// instruction is the largest element, the next one is quieter, and the ETA,
/// progress, missed-bus offer, off-route warning and arrival state sit below.
struct TripNavigationCard: View {
    @Bindable var model: AppModel
    let onEndTrip: () -> Void

    private var instruction: TripNavigationInstruction? {
        model.navigationInstruction
    }

    private var accent: Color {
        guard let instruction else { return .accentColor }
        if model.tripHasArrived { return .green }
        return instruction.isOffRoute ? .orange : .accentColor
    }

    var body: some View {
        if let instruction {
            VStack(alignment: .leading, spacing: 10) {
                header(instruction)

                Text(instruction.primary)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("trip-nav-primary")

                if let next = instruction.next, model.missedBusOffer == nil {
                    Text(next)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("trip-nav-next")
                }

                if let hint = instruction.turnHint {
                    Label(hint, systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("trip-nav-turn")
                }

                if instruction.isOffRoute {
                    Label(
                        "Off route — finding a new walking route",
                        systemImage: "location.slash.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("trip-nav-offroute")
                }

                if let offer = model.missedBusOffer {
                    missedBus(offer)
                }

                progress(instruction)
                endButton
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(accent.opacity(0.35), lineWidth: 1.5)
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("trip-navigation-card")
        }
    }

    private func header(_ instruction: TripNavigationInstruction) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: instruction.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background(accent.opacity(0.12), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                if let badge = lineBadge {
                    HStack(spacing: 4) {
                        Text(badge.emoji)
                            .font(.caption2)
                        Text(badge.name)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        badge.color.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .accessibilityLabel(Text("Line \(badge.name)"))
                }

                Text(instruction.phaseTitle.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Label {
                Text(Self.timeFormatter.string(from: instruction.arrival))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            } icon: {
                Image(systemName: model.tripHasArrived ? "checkmark.circle.fill" : "clock")
                    .font(.caption)
            }
            .foregroundStyle(model.tripHasArrived ? Color.green : Color.secondary)
            .accessibilityLabel(Text("Arrival time"))
            .accessibilityValue(Text(Self.timeFormatter.string(from: instruction.arrival)))
        }
    }

    private var lineBadge: (emoji: String, name: String, color: Color)? {
        guard let leg = model.focusedLeg,
              let routeIndex = leg.routeIndex,
              let route = model.store.route(at: routeIndex) else { return nil }
        let color = RouteColor.forRoute(route).color
        return (route.mode.emoji, route.shortName, color)
    }

    private func progress(_ instruction: TripNavigationInstruction) -> some View {
        let value = min(max(instruction.progress, 0), 1)
        let percent = Int((value * 100).rounded())
        return VStack(spacing: 4) {
            ProgressView(value: value)
                .tint(accent)
            HStack {
                Text("Trip progress")
                Spacer(minLength: 8)
                Text(verbatim: "\(percent)%")
                    .monospacedDigit()
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Trip progress"))
        .accessibilityValue(Text(verbatim: "\(percent)%"))
    }

    private func missedBus(_ offer: MissedBusOffer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Next departure")
                    .font(.caption.weight(.bold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
            }
            .foregroundStyle(.orange)

            if let next = offer.nextDeparture, let minutes = offer.minutesUntilNext {
                Text(
                    String(
                        format: String(localized: "Next departure at %@ (%lld min)"),
                        Self.timeFormatter.string(from: next),
                        minutes
                    )
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            } else {
                Text("No more departures today")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if offer.nextDeparture != nil {
                Button {
                    model.useNextDeparture()
                } label: {
                    Label("Use next departure", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
                .accessibilityIdentifier("trip-nav-next-departure")
            }
        }
        .padding(10)
        .background(
            Color.orange.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .contain)
    }

    private var endButton: some View {
        Button(action: onEndTrip) {
            Label("End trip", systemImage: "stop.fill")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(model.tripHasArrived ? .green : .red)
        .accessibilityIdentifier("trip-nav-end")
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
