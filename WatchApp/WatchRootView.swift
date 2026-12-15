import SwiftUI

struct WatchRootView: View {
    @State private var session = WatchSessionModel()

    var body: some View {
        TabView {
            WatchTripView(session: session)
                .tabItem {
                    Label("Trip", systemImage: "bus.fill")
                }
            WatchSavedPlacesView(session: session)
                .tabItem {
                    Label("Saved", systemImage: "bookmark.fill")
                }
        }
    }
}

private struct WatchTripView: View {
    let session: WatchSessionModel

    var body: some View {
        NavigationStack {
            ScrollView {
                if let trip = session.trip {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            WatchLineBadge(
                                shortName: trip.routeShortName,
                                colorHex: trip.lineColorHex
                            )
                            Text(trip.phase.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Text(trip.isRealtime ? "LIVE" : "SCHEDULED")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(trip.isRealtime ? Color.green : Color.gray)
                        }

                        Text(trip.message)
                            .font(.headline)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("Leg \(trip.legIndex) of \(trip.legCount)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 3) {
                            Label(trip.boardingStopName, systemImage: "arrow.up.circle.fill")
                                .lineLimit(1)
                            Label(trip.alightingStopName, systemImage: "arrow.down.circle.fill")
                                .lineLimit(1)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        HStack(spacing: 5) {
                            Text(WatchTime.text(trip.departure))
                            Text("–")
                            Text(WatchTime.text(trip.arrival))
                            Spacer(minLength: 0)
                            if let stops = trip.stopsRemaining, trip.phase == .onBoard {
                                Text(stops == 0 ? "At your stop" : "\(stops) left")
                                    .fontWeight(.semibold)
                            }
                        }
                        .font(.caption2.monospacedDigit())

                        Text("Updated \(WatchTime.text(trip.updatedAt))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)

                        Divider()
                        WatchPhoneStatus(isReachable: session.isReachable)
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "bus")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("No active trip")
                            .font(.headline)
                        Text("Follow a bus on your iPhone and its live progress appears here.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        WatchPhoneStatus(isReachable: session.isReachable)
                            .padding(.top, 4)
                    }
                    .padding(.top, 12)
                }
            }
            .navigationTitle("Trip")
            .containerBackground(.background, for: .navigation)
        }
    }
}

private struct WatchSavedPlacesView: View {
    let session: WatchSessionModel

    var body: some View {
        NavigationStack {
            List {
                if session.savedPlaces.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No saved places")
                                .font(.headline)
                            Text("Save a place on your iPhone and it syncs here.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                } else {
                    Section {
                        ForEach(session.savedPlaces) { place in
                            Button {
                                session.route(to: place)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.name)
                                        .font(.headline)
                                    if let subtitle = place.subtitle, !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Label("Route here", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text("Tap a place to open directions on your iPhone. The watch never loads live transit data itself.")
                            .font(.caption2)
                    }
                }

                if let status = session.routeStatus {
                    Section {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(session.isSending ? .secondary : .primary)
                    }
                }

                Section {
                    WatchPhoneStatus(isReachable: session.isReachable)
                }
            }
            .navigationTitle("Saved")
            .containerBackground(.background, for: .navigation)
        }
    }
}

private struct WatchPhoneStatus: View {
    let isReachable: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isReachable ? .green : .orange)
                .frame(width: 6, height: 6)
            Text(isReachable ? "iPhone connected" : "iPhone not reachable")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

private struct WatchLineBadge: View {
    let shortName: String
    let colorHex: String?

    var body: some View {
        Text(shortName)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(WatchLineColor.color(colorHex), in: Capsule())
    }
}

private enum WatchLineColor {
    static func color(_ hex: String?) -> Color {
        guard let hex else { return .green }
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return .green }
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        // ANM publishes white for many bus lines; white-on-white is unreadable.
        if red + green + blue > 2.4 {
            return Color(red: 0.02, green: 0.45, blue: 0.28)
        }
        return Color(red: red, green: green, blue: blue)
    }
}

private enum WatchTime {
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
