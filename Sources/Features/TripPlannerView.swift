import SwiftUI
import CoreLocation

struct TripPlannerView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    if !nearbyStops.isEmpty {
                        Section("Nearby stops") {
                            ForEach(nearbyStops, id: \.self) { index in
                                NavigationLink(value: index) {
                                    stopRow(index)
                                }
                            }
                        }
                    }
                    Section {
                        Text("Search for any stop in Naples, or pick one nearby.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Results") {
                        if visibleStops.isEmpty {
                            Text("No stops match “\(query)”.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(visibleStops, id: \.self) { index in
                            NavigationLink(value: index) {
                                stopRow(index)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Stop or destination")
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Int.self) { index in
                OffersView(model: model, destinationStopIndex: index)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { model.isShowingPlanner = false }
                }
            }
        }
    }

    private var nearbyStops: [Int] {
        guard let user = model.userCoordinate else { return [] }
        let sorted = model.store.stops.indices
            .compactMap { index -> (Int, CLLocationDistance)? in
                guard let stop = model.store.stop(at: index) else { return nil }
                let distance = CLLocation(latitude: stop.latitude, longitude: stop.longitude)
                    .distance(from: CLLocation(latitude: user.latitude, longitude: user.longitude))
                return (index, distance)
            }
            .sorted { $0.1 < $1.1 }
            .map { $0.0 }
        return uniqueByName(sorted).prefix(8).map { $0 }
    }

    private var visibleStops: [Int] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }

        let matches = model.store.stops.indices.filter { index in
            model.store.stops[index].name.localizedCaseInsensitiveContains(needle)
        }

        let sorted: [Int]
        if let user = model.userCoordinate {
            sorted = matches.sorted { a, b in
                distanceToUser(model.store.stops[a], user) < distanceToUser(model.store.stops[b], user)
            }
        } else {
            sorted = matches.sorted {
                model.store.stops[$0].name.localizedStandardCompare(model.store.stops[$1].name) == .orderedAscending
            }
        }
        return uniqueByName(sorted)
    }

    /// Naples feeds repeat the same stop name for each platform/operator;
    /// collapse them so the list is readable.
    private func uniqueByName(_ indices: [Int]) -> [Int] {
        var seen = Set<String>()
        return indices.filter { index in
            let name = model.store.stop(at: index)?.name
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            return seen.insert(name).inserted
        }
    }

    private func stopRow(_ index: Int) -> some View {
        let stop = model.store.stop(at: index)
        return HStack {
            Text(stop?.name ?? "Stop")
                .font(.subheadline)
            Spacer()
            if let user = model.userCoordinate, let stop {
                Text(distanceText(distanceToUser(stop, user)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func distanceToUser(_ stop: Stop, _ user: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: stop.latitude, longitude: stop.longitude)
            .distance(from: CLLocation(latitude: user.latitude, longitude: user.longitude))
    }

    private func distanceText(_ distance: CLLocationDistance) -> String {
        distance < 1000
            ? "\(Int(distance.rounded())) m"
            : String(format: "%.1f km", distance / 1000)
    }
}

struct OffersView: View {
    @ObservedObject var model: AppModel
    let destinationStopIndex: Int

    @State private var offers: [JourneyOffer] = []

    var body: some View {
        List {
            if offers.isEmpty {
                ContentUnavailableView(
                    "No direct line found",
                    systemImage: "bus",
                    description: Text("Try a nearby stop or another destination.")
                )
            } else {
                Section {
                    ForEach(Array(offers.enumerated()), id: \.element.id) { index, offer in
                        Button {
                            model.use(offer: offer)
                        } label: {
                            offerRow(offer, isPreferred: index == 0)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text(model.scorer.isUsingCoreML
                         ? "Ranked on-device with Core ML from your past choices (\(model.history.total) recorded trips)."
                         : "Ranked from your past choices (\(model.history.total) recorded trips).")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(destinationName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            offers = model.rankedOffers(to: destinationStopIndex)
        }
    }

    private var destinationName: String {
        model.store.stop(at: destinationStopIndex)?.name ?? "Destination"
    }

    private func offerRow(_ offer: JourneyOffer, isPreferred: Bool) -> some View {
        let route = model.store.route(at: offer.routeIndex)
        let boarding = model.store.stop(at: offer.boardingStopIndex)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(route?.shortName ?? "?")
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(minWidth: 40, minHeight: 26)
                    .padding(.horizontal, 4)
                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Text(route?.mode.emoji ?? "")

                Text(offer.headsign)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if isPreferred {
                    Text("PREFERRED")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.13), in: Capsule())
                }
            }

            Text("Board at \(boarding?.name ?? "stop") · \(Self.timeFormatter.string(from: offer.departure))")
                .font(.caption)

            Text("\(offer.stopCount) stops · \(offer.rideMinutes) min ride · \(offer.walkMinutes) min walk")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        return formatter
    }()
}
