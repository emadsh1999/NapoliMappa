@preconcurrency import WidgetKit
import SwiftUI
import UIKit

@main
struct HowToGoWidgets: WidgetBundle {
    init() {
        AppGroupSupport.logContainer(context: "widget")
    }

    var body: some Widget {
        HowToGoWidget()
        NextDeparturesWidget()
        TripWidget()
        LockScreenAccessoryWidget()
        TripLiveActivityWidget()
    }
}

// MARK: - Saved places widget (small + medium)

struct HowToGoWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HowToGoEntry

    var body: some View {
        Group {
            if entry.setupRequired {
                SetupRequiredWidgetView()
                    .padding(4)
            } else if family == .systemSmall {
                smallView
            } else {
                mediumView
            }
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
        .containerBackground(for: .widget) {
            Color(.systemBackground)
        }
    }

    // MARK: Small: map snapshot + nearest saved place

    private var smallView: some View {
        ZStack(alignment: .bottomLeading) {
            mapBackground

            LinearGradient(
                colors: [.clear, .black.opacity(0.72)],
                startPoint: .center,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 2) {
                if let place = entry.nearestPlace ?? entry.places.first {
                    HStack(spacing: 4) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption2)
                        Text(entry.nearestPlace == nil ? "Saved place" : "Nearest saved")
                            .textCase(.uppercase)
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.white.opacity(0.85))

                    Text(place.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                } else {
                    Text("HowToGo")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Open to choose a destination")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                }

                Text(updatedText)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(12)
        }
        .widgetURL(smallLink)
    }

    private var smallLink: URL? {
        if let place = entry.nearestPlace ?? entry.places.first {
            return SavedPlaceLink.url(for: place.id)
        }
        return appRouteURL
    }

    // MARK: Medium: map + up to three saved-place buttons

    private var mediumView: some View {
        ZStack {
            mapBackground

            LinearGradient(
                colors: [.black.opacity(0.55), .clear, .black.opacity(0.62)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Label("HowToGo", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 4)
                    Text(updatedText)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                }

                Spacer(minLength: 0)

                if entry.places.isEmpty {
                    Text("Save a place in HowToGo to reach it here.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    HStack(spacing: 7) {
                        ForEach(entry.places.prefix(3)) { place in
                            Link(destination: SavedPlaceLink.url(for: place.id) ?? appRouteURL) {
                                HStack(spacing: 4) {
                                    Image(systemName: "bookmark.fill")
                                        .font(.caption2)
                                    Text(place.name)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity)
                                .background(.black.opacity(0.5), in: Capsule())
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
        .widgetURL(appRouteURL)
    }

    private var updatedText: String {
        guard let lastKnown = entry.lastKnownLocation else {
            return String(localized: "No location yet")
        }
        return String(format: String(localized: "Updated %@"), widgetTimeText(lastKnown.updatedAt))
    }

    @ViewBuilder
    private var mapBackground: some View {
        if let snapshot = entry.snapshot {
            Image(uiImage: snapshot)
                .resizable()
                .scaledToFill()
                .clipped()
        } else {
            LinearGradient(
                colors: [Color(red: 0.12, green: 0.30, blue: 0.25), Color(red: 0.05, green: 0.12, blue: 0.16)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

struct HowToGoWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: HowToGoWidgetKind.savedPlaces.rawValue,
            provider: HowToGoProvider(kind: .savedPlaces)
        ) { entry in
            HowToGoWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Saved places")
        .description("Your saved places and nearest stop, without calling the live bus feed.")
        .supportedFamilies([.systemSmall, .systemMedium])
        // The map is the widget background. iOS 17 applies default content
        // margins unless the widget opts out, which would frame it in a slab
        // of system background instead of filling the family.
        .contentMarginsDisabled()
    }
}
