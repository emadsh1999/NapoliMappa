import WidgetKit
import SwiftUI

/// Lock Screen accessory widget for the favourite stop, the current trip or
/// the nearest saved place. Accessory families are always rendered in the
/// system's tint/vibrant modes, so the layout relies on SF Symbols, semantic
/// text styles and a single `.widgetAccentable()` group rather than colour.
struct LockScreenAccessoryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HowToGoEntry

    var body: some View {
        content
            .widgetURL(linkURL)
            .containerBackground(for: .widget) {
                if family == .accessoryCircular {
                    AccessoryWidgetBackground()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        default:
            inline
        }
    }

    // MARK: Data selection

    private var trip: WidgetCurrentTrip? {
        entry.setupRequired ? nil : entry.currentTrip
    }

    private var nextDeparture: WidgetDeparture? {
        entry.setupRequired ? nil : entry.departures.first
    }

    private var savedPlace: SavedPlace? {
        entry.setupRequired ? nil : (entry.nearestPlace ?? entry.places.first)
    }

    private var linkURL: URL {
        if entry.setupRequired { return appRouteURL }
        if trip != nil { return TripActivityLink.url }
        if let stop = entry.favouriteStop { return stop.linkURL }
        if let place = savedPlace { return SavedPlaceLink.url(for: place.id) ?? appRouteURL }
        return appRouteURL
    }

    // MARK: Circular

    @ViewBuilder
    private var circular: some View {
        if let trip {
            VStack(spacing: 0) {
                Image(systemName: trip.symbolName)
                    .font(.caption)
                Text(trip.lineName)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .widgetAccentable()
                Text(widgetMinutesText(until: trip.arrival, from: entry.date))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
        } else if let departure = nextDeparture {
            VStack(spacing: 0) {
                Image(systemName: departure.mode.symbolName)
                    .font(.caption)
                Text(widgetMinutesText(until: departure.departure, from: entry.date))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .widgetAccentable()
                Text(departure.lineName)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine)
        } else if let place = savedPlace {
            VStack(spacing: 1) {
                Image(systemName: "bookmark.fill")
                    .font(.caption)
                Text(place.name)
                    .font(.caption2.weight(.bold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                    .widgetAccentable()
            }
        } else {
            VStack(spacing: 2) {
                Image(systemName: "arrow.up.forward.app.fill")
                    .font(.body)
                Text("HowToGo")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
        }
    }

    // MARK: Rectangular

    @ViewBuilder
    private var rectangular: some View {
        if let trip {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: trip.symbolName)
                    Text(trip.lineName)
                        .font(.caption.weight(.bold))
                    Spacer(minLength: 2)
                    Text(widgetMinutesText(until: trip.arrival, from: entry.date))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                }
                .widgetAccentable()
                Text(trip.instruction)
                    .font(.headline.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(trip.destinationName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else if let departure = nextDeparture {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: departure.mode.symbolName)
                    Text(departure.lineName)
                        .font(.caption.weight(.bold))
                    Spacer(minLength: 2)
                    Text(widgetMinutesText(until: departure.departure, from: entry.date))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                }
                .widgetAccentable()
                Text(departure.headsign)
                    .font(.headline.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text("\(widgetTimeText(departure.departure)) · \(departure.stopName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else if let place = savedPlace {
            VStack(alignment: .leading, spacing: 2) {
                Label("Saved place", systemImage: "bookmark.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(place.name)
                    .font(.headline.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .widgetAccentable()
                if let subtitle = place.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Label("HowToGo", systemImage: "arrow.up.forward.app.fill")
                    .font(.caption.weight(.bold))
                Text(entry.setupRequired ? "Open HowToGo once to set up" : "Open HowToGo to choose a destination")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    // MARK: Inline

    @ViewBuilder
    private var inline: some View {
        if let trip {
            Label("\(trip.lineName) · \(trip.instruction)", systemImage: trip.symbolName)
        } else if let departure = nextDeparture {
            Label(
                "\(departure.lineName) \(widgetMinutesText(until: departure.departure, from: entry.date)) · \(departure.headsign)",
                systemImage: departure.mode.symbolName
            )
        } else if let place = savedPlace {
            Label(place.name, systemImage: "bookmark.fill")
        } else {
            Label("Open HowToGo", systemImage: "arrow.up.forward.app")
        }
    }
}

struct LockScreenAccessoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: HowToGoWidgetKind.lockScreen.rawValue,
            provider: HowToGoProvider(kind: .lockScreen)
        ) { entry in
            LockScreenAccessoryWidgetView(entry: entry)
        }
        .configurationDisplayName("Next departure")
        .description("Your next departure, current trip or nearest saved place on the Lock Screen.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
