import WidgetKit
import SwiftUI

/// Home Screen Trip widget. It only shows a trip while one is actually being
/// followed; otherwise it explains how to start one. Tapping opens the
/// followed trip in the app (`howtogo://trip`).
struct TripWidgetView: View {
    let entry: HowToGoEntry

    var body: some View {
        Group {
            if entry.setupRequired {
                SetupRequiredWidgetView()
            } else if let trip = entry.currentTrip {
                activeTrip(trip)
            } else {
                idle
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .widgetURL(entry.currentTrip == nil ? appRouteURL : TripActivityLink.url)
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
        .containerBackground(for: .widget) {
            Color(.systemBackground)
        }
    }

    private func activeTrip(_ trip: WidgetCurrentTrip) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                WidgetLineBadge(name: trip.lineName, colorHex: trip.routeColorHex)
                if !trip.phaseTitle.isEmpty {
                    Text(trip.phaseTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: trip.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Text(trip.instruction)
                .font(.headline.weight(.bold))
                .lineLimit(3)
                .minimumScaleFactor(0.82)
                .widgetAccentable()

            if let next = trip.nextStep, !next.isEmpty {
                Text(next)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(trip.destinationName)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let remaining = trip.stopsRemaining, remaining > 0 {
                        Text(remaining == 1 ? "1 stop" : "\(remaining) stops")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                ProgressView(value: trip.progress)
                    .progressViewStyle(.linear)
                    .tint(Color(widgetHex: trip.routeColorHex) ?? .accentColor)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "location.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text("No trip running")
                .font(.headline.weight(.bold))
                .lineLimit(2)
            Text("Start a trip in HowToGo to follow it here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            Spacer(minLength: 0)
        }
    }
}

struct TripWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: HowToGoWidgetKind.trip.rawValue,
            provider: HowToGoProvider(kind: .trip)
        ) { entry in
            TripWidgetView(entry: entry)
        }
        .configurationDisplayName("Current trip")
        .description("Follow the trip you started in HowToGo. Idle when no trip is running.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
