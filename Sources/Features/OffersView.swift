import SwiftUI

struct OffersView: View {
    @Bindable var model: AppModel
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
