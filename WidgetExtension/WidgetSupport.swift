import WidgetKit
import SwiftUI
import MapKit
import UIKit

/// Widget kinds shared with `AppModel` through `SharedLocationStore.widgetKind`
/// (saved places) and the three new timeline widgets.
enum HowToGoWidgetKind: String, Sendable {
    case savedPlaces = "HowToGoWidget"
    case nextDepartures = "HowToGoNextDepartures"
    case trip = "HowToGoTrip"
    case lockScreen = "HowToGoLockScreen"
}

/// One WidgetKit entry. Every widget reads the same App Group payload; the
/// view picks the slice it renders. `setupRequired` is true only when the
/// shared payload is missing or has an unknown version; `isPlaceholder` marks
/// the redacted stand-in returned synchronously by `placeholder(in:)`.
struct HowToGoEntry: TimelineEntry {
    let date: Date
    let payload: WidgetPayload?
    let nearestPlace: SavedPlace?
    let snapshot: UIImage?
    let isPlaceholder: Bool
    let setupRequired: Bool

    var places: [SavedPlace] { payload?.savedPlaces ?? [] }
    var favouriteStop: WidgetFavouriteStop? { payload?.favouriteStop }
    var departures: [WidgetDeparture] { payload?.nextDepartures ?? [] }
    var currentTrip: WidgetCurrentTrip? { payload?.currentTrip }
    var lastKnownLocation: SharedLocation? { payload?.lastKnownLocation }

    static func make(
        payload: WidgetPayload,
        nearestPlace: SavedPlace?,
        snapshot: UIImage? = nil,
        isPlaceholder: Bool = false
    ) -> HowToGoEntry {
        HowToGoEntry(
            date: payload.generatedAt,
            payload: payload,
            nearestPlace: nearestPlace,
            snapshot: snapshot,
            isPlaceholder: isPlaceholder,
            setupRequired: false
        )
    }

    /// Synchronous redacted stand-in for the widget gallery and Home Screen
    /// edit mode. Uses sample data only; never touches disk or MapKit.
    static func placeholder() -> HowToGoEntry {
        let payload = WidgetPayload.sample()
        let nearest = SavedPlaceSelection.nearest(
            to: payload.lastKnownLocation?.coordinate,
            in: payload.savedPlaces
        )
        return HowToGoEntry(
            date: Date(),
            payload: payload,
            nearestPlace: nearest,
            snapshot: nil,
            isPlaceholder: true,
            setupRequired: false
        )
    }

    /// Real timeline/snapshot state when the App Group has no payload yet.
    static func setupRequired(date: Date) -> HowToGoEntry {
        HowToGoEntry(
            date: date,
            payload: nil,
            nearestPlace: nil,
            snapshot: nil,
            isPlaceholder: false,
            setupRequired: true
        )
    }
}

/// Creates entries/timelines for all four widgets from the single shared
/// payload. Only the saved-places widget renders a MapKit snapshot; the other
/// widgets stay fast and fully deterministic.
enum WidgetEntryFactory {
    static func snapshotEntry(
        kind: HowToGoWidgetKind,
        family: WidgetFamily,
        payload: WidgetPayload?,
        isPreview: Bool
    ) async -> HowToGoEntry {
        let now = Date()
        if isPreview {
            return sampleEntry(now: now)
        }
        guard let payload else {
            // The gallery shows realistic, populated sample content — never
            // a blank widget and never an empty state.
            return sampleEntry(now: now)
        }
        return await makeEntry(
            kind: kind,
            family: family,
            payload: payload,
            date: now,
            snapshot: nil,
            isPlaceholder: false
        )
    }

    private static func sampleEntry(now: Date) -> HowToGoEntry {
        let sample = WidgetPayload.sample(now: now)
        let nearest = SavedPlaceSelection.nearest(
            to: sample.lastKnownLocation?.coordinate,
            in: sample.savedPlaces
        )
        return HowToGoEntry(
            date: now,
            payload: sample,
            nearestPlace: nearest,
            snapshot: nil,
            isPlaceholder: false,
            setupRequired: false
        )
    }

    static func timelineEntries(
        kind: HowToGoWidgetKind,
        family: WidgetFamily,
        payload: WidgetPayload?,
        now: Date
    ) async -> [HowToGoEntry] {
        guard let payload else {
            return [.setupRequired(date: now)]
        }
        var snapshot: UIImage?
        if kind == .savedPlaces {
            snapshot = await mapSnapshot(payload: payload, family: family)
        }
        let count: Int
        switch kind {
        case .nextDepartures, .lockScreen:
            // Five one-minute entries let countdowns tick down inside the
            // WidgetKit timeline without extra reloads.
            count = 5
        case .savedPlaces, .trip:
            count = 1
        }
        var entries: [HowToGoEntry] = []
        entries.reserveCapacity(count)
        for minute in 0..<count {
            let date = now.addingTimeInterval(TimeInterval(minute * 60))
            entries.append(
                await makeEntry(
                    kind: kind,
                    family: family,
                    payload: payload,
                    date: date,
                    snapshot: snapshot,
                    isPlaceholder: false
                )
            )
        }
        return entries
    }

    private static func makeEntry(
        kind: HowToGoWidgetKind,
        family: WidgetFamily,
        payload: WidgetPayload,
        date: Date,
        snapshot: UIImage?,
        isPlaceholder: Bool
    ) async -> HowToGoEntry {
        var image = snapshot
        if image == nil, kind == .savedPlaces, !isPlaceholder {
            image = await mapSnapshot(payload: payload, family: family)
        }
        let nearest = SavedPlaceSelection.nearest(
            to: payload.lastKnownLocation?.coordinate,
            in: payload.savedPlaces
        )
        return HowToGoEntry(
            date: date,
            payload: payload,
            nearestPlace: nearest,
            snapshot: image,
            isPlaceholder: isPlaceholder,
            setupRequired: false
        )
    }

    private static func mapSnapshot(
        payload: WidgetPayload,
        family: WidgetFamily
    ) async -> UIImage? {
        let nearest = SavedPlaceSelection.nearest(
            to: payload.lastKnownLocation?.coordinate,
            in: payload.savedPlaces
        )
        let center = payload.lastKnownLocation?.coordinate
            ?? nearest?.coordinate
            ?? payload.savedPlaces.first?.coordinate
            ?? CLLocationCoordinate2D(latitude: 40.8518, longitude: 14.2681)
        let size = family == .systemSmall
            ? CGSize(width: 360, height: 360)
            : CGSize(width: 720, height: 320)
        return await WidgetMapSnapshot.image(centeredOn: center, size: size)
    }
}

/// Shared timeline provider. Placeholders are synchronous stand-ins;
/// snapshots return real shared data when present and sample data when the
/// user has not configured anything yet; timelines return the setup state
/// when the App Group payload is missing or from another schema version.
struct HowToGoProvider: TimelineProvider {
    let kind: HowToGoWidgetKind

    func placeholder(in context: Context) -> HowToGoEntry {
        .placeholder()
    }

    func getSnapshot(in context: Context, completion: @escaping (HowToGoEntry) -> Void) {
        nonisolated(unsafe) let completion = completion
        let family = context.family
        let isPreview = context.isPreview
        let kind = self.kind
        Task {
            let payload = WidgetPayloadStore.load()
            let entry = await WidgetEntryFactory.snapshotEntry(
                kind: kind,
                family: family,
                payload: payload,
                isPreview: isPreview
            )
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HowToGoEntry>) -> Void) {
        nonisolated(unsafe) let completion = completion
        let family = context.family
        let kind = self.kind
        Task {
            let now = Date()
            let payload = WidgetPayloadStore.load()
            if payload == nil {
                AppGroupSupport.logContainer(context: "widget")
            }
            let entries = await WidgetEntryFactory.timelineEntries(
                kind: kind,
                family: family,
                payload: payload,
                now: now
            )
            let refresh = Calendar.current.date(
                byAdding: .minute,
                value: SharedLocationStore.timelineMinutes,
                to: now
            ) ?? now.addingTimeInterval(TimeInterval(SharedLocationStore.timelineMinutes * 60))
            completion(Timeline(entries: entries, policy: .after(refresh)))
        }
    }
}

/// Renders the muted map background for the saved-places widget. WidgetKit
/// archives every rendered entry and rejects images larger than the family's
/// allowed pixel area (`WidgetArchiver.ArchivingError.imageTooLarge`): a
/// 360 pt square at @3x is 1080x1080 (1,166,400 px²) and failed to archive on
/// iOS 27. Rendering at 2x keeps both families under the 1,069,415 px²
/// `systemSmall` limit (720x720 = 518,400; 1440x640 = 921,600) while staying
/// sharp for the 164 pt small and 350 pt medium slots.
enum WidgetMapSnapshot {
    static let scale: CGFloat = 2

    static func pixelSize(for size: CGSize) -> CGSize {
        CGSize(width: size.width * scale, height: size.height * scale)
    }

    static func image(centeredOn center: CLLocationCoordinate2D, size: CGSize) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: center,
            latitudinalMeters: 2_600,
            longitudinalMeters: 2_600
        )
        options.size = size
        options.scale = scale
        options.mapType = .mutedStandard
        options.pointOfInterestFilter = .excludingAll
        let snapshotter = MKMapSnapshotter(options: options)
        return await withCheckedContinuation { continuation in
            snapshotter.start(with: DispatchQueue.global(qos: .utility)) { snapshot, _ in
                continuation.resume(returning: snapshot?.image)
            }
        }
    }
}

// MARK: - Shared appearance helpers

extension Color {
    init?(widgetHex hex: String?) {
        guard let hex else { return nil }
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// Black or white label ink with the better contrast against a line hue.
    static func widgetLabel(for hex: String?) -> Color {
        guard let hex = hex?.trimmingCharacters(in: CharacterSet.alphanumerics.inverted),
              hex.count == 6,
              let value = UInt64(hex, radix: 16) else {
            return .white
        }
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance > 0.62 ? .black : .white
    }
}

/// Small line pill shared by Home Screen widgets. Uses a solid line colour
/// with contrast-checked ink so light (yellow/tram) lines stay readable.
struct WidgetLineBadge: View {
    let name: String
    let colorHex: String?

    var body: some View {
        Text(name)
            .font(.caption.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(Self.ink(for: colorHex))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var background: Color {
        Color(widgetHex: colorHex) ?? .accentColor
    }

    private static func ink(for hex: String?) -> Color {
        Color(widgetHex: hex) == nil ? .white : Color.widgetLabel(for: hex)
    }
}

/// Shared setup placeholder shown by every real widget timeline when the App
/// Group payload is absent or has an incompatible version.
struct SetupRequiredWidgetView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "arrow.up.forward.app.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Open HowToGo once to set up")
                .font(.headline.weight(.bold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text("Your widgets will show saved places, departures and trips from here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

func widgetMinutesText(until date: Date, from reference: Date) -> String {
    let seconds = date.timeIntervalSince(reference)
    if seconds <= 45 { return String(localized: "Due") }
    let minutes = max(1, Int((seconds / 60).rounded(.up)))
    return String(format: String(localized: "%lld min"), minutes)
}

func widgetTimeText(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

extension WidgetFavouriteStop {
    var linkURL: URL {
        SavedPlaceLink.url(for: placeID) ?? appRouteURL
    }
}

var appRouteURL: URL {
    URL(string: "howtogo://route") ?? URL(fileURLWithPath: "/")
}
