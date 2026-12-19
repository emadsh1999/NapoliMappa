import WidgetKit
import SwiftUI

/// Home Screen next departures widget for the rider's favourite saved stop.
/// The departure list is computed by the app and written to the App Group; the
/// widget only renders it. With no favourite stop it shows a clear empty state
/// instead of inventing departures.
struct NextDeparturesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HowToGoEntry

    var body: some View {
        Group {
            if entry.setupRequired {
                SetupRequiredWidgetView()
            } else if let stop = entry.favouriteStop {
                VStack(alignment: .leading, spacing: family == .systemSmall ? 7 : 9) {
                    header(for: stop)
                    if entry.departures.isEmpty {
                        Spacer(minLength: 0)
                        Text("No more departures today")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    } else {
                        VStack(alignment: .leading, spacing: family == .systemSmall ? 5 : 7) {
                            ForEach(Array(entry.departures.prefix(family == .systemSmall ? 2 : 3))) { departure in
                                DepartureRow(
                                    departure: departure,
                                    reference: entry.date,
                                    compact: family == .systemSmall
                                )
                            }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Next departures", systemImage: "clock")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("No favourite stop yet")
                        .font(.headline.weight(.bold))
                        .lineLimit(2)
                    Text("Save a stop in HowToGo to see next departures.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .widgetURL(linkURL)
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
        .containerBackground(for: .widget) {
            Color(.systemBackground)
        }
    }

    private func header(for stop: WidgetFavouriteStop) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Next departures")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(stop.name)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            Image(systemName: "clock")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var linkURL: URL {
        entry.favouriteStop?.linkURL ?? appRouteURL
    }
}

private struct DepartureRow: View {
    let departure: WidgetDeparture
    let reference: Date
    let compact: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            WidgetLineBadge(name: departure.lineName, colorHex: departure.colorHex)
            VStack(alignment: .leading, spacing: 1) {
                Text(departure.headsign)
                    .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
                if !compact {
                    Text("\(widgetTimeText(departure.departure)) · \(departure.stopName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(widgetMinutesText(until: departure.departure, from: reference))
                .font(compact ? .subheadline.weight(.bold) : .headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .widgetAccentable()
        }
        .accessibilityElement(children: .combine)
    }
}

struct NextDeparturesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: HowToGoWidgetKind.nextDepartures.rawValue,
            provider: HowToGoProvider(kind: .nextDepartures)
        ) { entry in
            NextDeparturesWidgetView(entry: entry)
        }
        .configurationDisplayName("Next departures")
        .description("Upcoming departures from your favourite saved stop.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
