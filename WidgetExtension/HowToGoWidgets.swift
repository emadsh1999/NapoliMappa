@preconcurrency import WidgetKit
import SwiftUI
import MapKit
import UIKit

@main
struct HowToGoWidgets: WidgetBundle {
    var body: some Widget {
        HowToGoWidget()
        TripLiveActivityWidget()
    }
}

struct HowToGoEntry: TimelineEntry {
    let date: Date
    let lastKnown: SharedLocation?
    let places: [SavedPlace]
    let nearestPlace: SavedPlace?
    let snapshot: UIImage?
}

struct HowToGoProvider: TimelineProvider {
    func placeholder(in context: Context) -> HowToGoEntry {
        HowToGoEntry(
            date: Date(),
            lastKnown: nil,
            places: [],
            nearestPlace: nil,
            snapshot: nil
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (HowToGoEntry) -> Void) {
        nonisolated(unsafe) let completion = completion
        let family = context.family
        Task {
            completion(await makeEntry(family: family))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HowToGoEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        let family = context.family
        Task {
            let now = Date()
            let entry = await makeEntry(family: family, now: now)
            // Inside the requested 15–30 minute window, and slow enough that
            // a widget does not hammer MapKit.
            let minutes = SharedLocationStore.timelineMinutes
            let next = Calendar.current.date(byAdding: .minute, value: minutes, to: now)
                ?? now.addingTimeInterval(TimeInterval(minutes * 60))
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    private func makeEntry(family: WidgetFamily, now: Date = Date()) async -> HowToGoEntry {
        let places = SavedPlaceStorage.load()
        let lastKnown = SharedLocationStore.lastKnown()
        let nearest = SavedPlaceSelection.nearest(to: lastKnown?.coordinate, in: places)
        let center = lastKnown?.coordinate
            ?? nearest?.coordinate
            ?? places.first?.coordinate
            ?? CLLocationCoordinate2D(latitude: 40.8518, longitude: 14.2681)
        let size = family == .systemSmall
            ? CGSize(width: 360, height: 360)
            : CGSize(width: 720, height: 320)
        let snapshot = await WidgetMapSnapshot.image(centeredOn: center, size: size)
        return HowToGoEntry(
            date: now,
            lastKnown: lastKnown,
            places: places,
            nearestPlace: nearest,
            snapshot: snapshot
        )
    }

}

enum WidgetMapSnapshot {
    static func image(centeredOn center: CLLocationCoordinate2D, size: CGSize) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: center,
            latitudinalMeters: 2_600,
            longitudinalMeters: 2_600
        )
        options.size = size
        options.mapType = .mutedStandard
        options.showsBuildings = false
        options.pointOfInterestFilter = .excludingAll
        let snapshotter = MKMapSnapshotter(options: options)
        return await withCheckedContinuation { continuation in
            snapshotter.start(with: DispatchQueue.global(qos: .utility)) { snapshot, _ in
                continuation.resume(returning: snapshot?.image)
            }
        }
    }
}

struct HowToGoWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HowToGoEntry

    var body: some View {
        Group {
            if family == .systemSmall {
                smallView
            } else {
                mediumView
            }
        }
        .containerBackground(for: .widget) {
            Color(.systemBackground)
        }
    }

    // MARK: Small: map snapshot + nearest saved place

    private var smallView: some View {
        ZStack(alignment: .bottomLeading) {
            mapBackground(cornerRadius: 0)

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
                        Text(entry.nearestPlace == nil ? "SAVED PLACE" : "NEAREST SAVED")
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
        return URL(string: "howtogo://route")
    }

    // MARK: Medium: map + up to three saved-place buttons

    private var mediumView: some View {
        ZStack {
            mapBackground(cornerRadius: 0)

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
                            Link(destination: SavedPlaceLink.url(for: place.id) ?? appURL) {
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
        .widgetURL(appURL)
    }

    private var appURL: URL {
        URL(string: "howtogo://route") ?? URL(fileURLWithPath: "/")
    }

    private var updatedText: String {
        guard let lastKnown = entry.lastKnown else { return "No location yet" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return "Updated \(formatter.string(from: lastKnown.updatedAt))"
    }

    @ViewBuilder
    private func mapBackground(cornerRadius: CGFloat) -> some View {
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
        StaticConfiguration(kind: SharedLocationStore.widgetKind, provider: HowToGoProvider()) { entry in
            HowToGoWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("HowToGo")
        .description("Your last-known location and saved places, without calling the live bus feed.")
        .supportedFamilies([.systemSmall, .systemMedium])
        // The map is the widget background. iOS 17 applies default content
        // margins unless the widget opts out, which would frame it in a slab
        // of system background instead of filling the family.
        .contentMarginsDisabled()
    }
}
