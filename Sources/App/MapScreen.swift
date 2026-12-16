import SwiftUI
import UIKit

struct MapScreen: View {
    @State private var model: AppModel
    @State private var isCardPresented = true
    @State private var selectedDetent: PresentationDetent = .medium
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(model: AppModel? = nil) {
        _model = State(initialValue: model ?? AppModel())
    }

    private var usesSideSheet: Bool {
        horizontalSizeClass == .regular || verticalSizeClass == .compact
    }

    var body: some View {
        Group {
            if usesSideSheet {
                sideSheetLayout
            } else {
                compactLayout
            }
        }
        .onOpenURL { url in
            model.handleDeepLink(url)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.refreshRecentSearches()
            }
        }
    }

    private var compactLayout: some View {
        mapContent(trailingInset: 0)
            .sheet(isPresented: $isCardPresented) {
                MapCardView(
                    model: model,
                    selectedDetent: $selectedDetent,
                    isSideSheet: false
                )
                .presentationDetents([.height(150), .medium, .large], selection: $selectedDetent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
                .interactiveDismissDisabled()
            }
    }

    private var sideSheetLayout: some View {
        GeometryReader { proxy in
            let panelWidth = min(400, max(320, proxy.size.width * 0.42))
            ZStack(alignment: .trailing) {
                mapContent(trailingInset: panelWidth + 24)

                MapCardView(
                    model: model,
                    selectedDetent: $selectedDetent,
                    isSideSheet: true
                )
                .frame(width: panelWidth)
                .frame(maxHeight: .infinity)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.16), radius: 18, y: 6)
                .padding(.trailing, 12)
                .padding(.vertical, 12)
                .accessibilitySortPriority(0)
            }
        }
    }

    private func mapContent(trailingInset: CGFloat) -> some View {
        TransitMapView(model: model)
            .ignoresSafeArea()
            .accessibilityLabel("Map of Naples")
            .accessibilityIdentifier("map")
            .accessibilitySortPriority(1)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 10) {
                    header
                    freshnessBanner
                    locationBanner
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.trailing, trailingInset)
            }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)

            Button {
                model.openSavedPlaces()
            } label: {
                Image(systemName: "bookmark.fill")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Saved places")

            Button {
                model.recenterOnUser()
            } label: {
                Image(systemName: model.hasLocationFix ? "location.fill" : "location")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.userCoordinate == nil)
            .accessibilityLabel("Center on my location")

            Button {
                model.openSettings()
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings and personalisation")
        }
    }

    // MARK: - Data freshness

    @ViewBuilder
    private var freshnessBanner: some View {
        if let message = model.dataFreshness.message {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("Transit data warning")
        }
    }

    // MARK: - Location status

    @ViewBuilder
    private var locationBanner: some View {
        switch model.locationState {
        case .denied:
            HStack(spacing: 8) {
                Image(systemName: "location.slash.fill")
                    .foregroundStyle(.orange)
                Text("Location is off — the map can't show where you are.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
                .font(.caption.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())

        case .unavailable:
            HStack(spacing: 8) {
                Image(systemName: "location.slash")
                    .foregroundStyle(.orange)
                Text("No GPS fix yet. Move near a window or check Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())

        case .requesting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Finding your location…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())

        case .idle, .live, .demo:
            EmptyView()
        }
    }
}

// MARK: - Previews

#Preview("Live map") {
    MapScreen(model: AppModel(preview: true))
}

#Preview("Directions") {
    DirectionsView(model: AppModel(preview: true))
}
