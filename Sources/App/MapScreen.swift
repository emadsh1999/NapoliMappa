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
    @Namespace private var glassNamespace
    #if DEBUG
    @State private var debugStatus = ""
    private let showsDebugStatus = ProcessInfo.processInfo.environment["DEMO_UI_STATUS"] == "1"
    #endif

    init(model: AppModel? = nil) {
        _model = State(initialValue: model ?? AppModel.shared)
    }

    private var mapControls: MapControlsModel { model.mapControlsModel }

    var body: some View {
        Group {
            compactLayout
        }
        .environment(model.searchModel)
        .environment(model.savedPlacesModel)
        .environment(model.mapControlsModel)
        .overlay(alignment: .bottomLeading) {
            debugStatusOverlay
        }
        .onOpenURL { url in
            model.handleDeepLink(url)
        }
        .onChange(of: scenePhase) { _, phase in
            model.setSceneActive(phase == .active)
            if phase == .active {
                model.searchModel.refreshRecents()
            }
        }
        // Track size class changes (rotation) so the map view re-renders and
        // re-applies stop annotations after a rotate.
        .onChange(of: horizontalSizeClass) { _, _ in }
        .onChange(of: verticalSizeClass) { _, _ in }
    }

    private var compactLayout: some View {
        GeometryReader { proxy in
            // The sheet covers the map from the selected detent down; keep
            // the stop timing card clear of the sheet so it never opens
            // underneath the medium detent's default position.
            mapContent(trailingInset: 0, cardBottomInset: sheetInset(for: selectedDetent, height: proxy.size.height))
                .sheet(isPresented: $isCardPresented) {
                    MapCardView(
                        model: model,
                        selectedDetent: $selectedDetent
                    )
                    .presentationDetents([.height(150), .medium, .large], selection: $selectedDetent)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(24)
                    .interactiveDismissDisabled()
                }
        }
    }

    /// Vertical space the compact bottom sheet covers at each detent, so the
    /// map can keep the stop timing card inside the visible part of the map.
    private func sheetInset(for detent: PresentationDetent, height: CGFloat) -> CGFloat {
        if detent == .large {
            return height * 0.86
        }
        if detent == .height(150) {
            return 150
        }
        return height * 0.5
    }

    private func mapContent(trailingInset: CGFloat, cardBottomInset: CGFloat) -> some View {
        TransitMapView(
            model: model,
            is3D: mapControls.is3D,
            style: mapControls.style,
            isActive: scenePhase == .active,
            cardBottomInset: cardBottomInset,
            onStatusChange: statusChangeHandler
        )
            .ignoresSafeArea()
            .accessibilityLabel("Map of Naples")
            .accessibilityIdentifier("map")
            .accessibilitySortPriority(1)
            .safeAreaInset(edge: .top, spacing: 0) {
                GlassGroup(spacing: 10) {
                    VStack(spacing: 10) {
                        header
                        freshnessBanner
                        locationBanner
                        outsideServiceAreaBanner
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.trailing, trailingInset)
            }
    }

    private var statusChangeHandler: ((String) -> Void)? {
        #if DEBUG
        guard showsDebugStatus else { return nil }
        return { debugStatus = $0 }
        #else
        return nil
        #endif
    }

    @ViewBuilder
    private var debugStatusOverlay: some View {
        #if DEBUG
        if showsDebugStatus {
            Text(debugStatus)
                .font(.system(size: 7, weight: .regular, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .padding(2)
                .allowsHitTesting(false)
                .accessibilityIdentifier("map-debug-status")
                .accessibilityLabel(debugStatus)
        }
        #endif
    }

    // MARK: - Header

    private var header: some View {
        MapHeaderControls(model: model, namespace: glassNamespace)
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
            .glassBackground(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .glassSurfaceID("banner-freshness", in: glassNamespace)
            .accessibilityLabel("Transit data warning")
        }
    }

    // MARK: - Location status

    @ViewBuilder
    private var locationBanner: some View {
        if model.isSearchingForUserLocation {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Searching for location…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .glassBackground(Capsule())
            .glassSurfaceID("banner-searching-location", in: glassNamespace)
            .accessibilityIdentifier("banner-searching-location")
        } else {
            locationStateBanner
        }
    }

    /// Dismissible status line shown when the last accepted fix is valid but
    /// outside the Naples service area: the map keeps the Naples camera,
    /// search/routes/lines keep working.
    @ViewBuilder
    private var outsideServiceAreaBanner: some View {
        if let message = model.outsideServiceAreaMessage {
            HStack(spacing: 8) {
                Image(systemName: "location.circle")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Dismiss") {
                    model.dismissOutsideServiceArea()
                }
                .font(.caption.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .glassBackground(Capsule())
            .glassSurfaceID("banner-outside-service-area", in: glassNamespace)
            .accessibilityIdentifier("banner-outside-service-area")
        }
    }

    @ViewBuilder
    private var locationStateBanner: some View {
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
            .glassBackground(Capsule())
            .glassSurfaceID("banner-location", in: glassNamespace)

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
            .glassBackground(Capsule())
            .glassSurfaceID("banner-location", in: glassNamespace)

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
            .glassBackground(Capsule())
            .glassSurfaceID("banner-location", in: glassNamespace)

        case .idle, .live, .demo:
            EmptyView()
        }
    }
}

/// Floating map controls. Reads the map controls and saved places view
/// models from the environment so the header does not own any of their state.
private struct MapHeaderControls: View {
    let model: AppModel
    let namespace: Namespace.ID
    @Environment(MapControlsModel.self) private var mapControls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Four equal 44 pt glass controls, evenly spaced and trailing-aligned
        // above the map. No settings entry: every preference is fixed.
        HStack(spacing: 10) {
            Spacer(minLength: 0)

            Button {
                model.openSavedPlaces()
            } label: {
                mapControlIcon("bookmark.fill")
                    .glassSurfaceID("map-saved", in: namespace)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Saved places")

            Menu {
                Picker(
                    "Map style",
                    selection: Binding(
                        get: { mapControls.style },
                        set: { mapControls.style = $0 }
                    )
                ) {
                    ForEach(MapLayerOption.allCases) { option in
                        Label(option.title, systemImage: option.symbolName)
                            .tag(option)
                    }
                }
            } label: {
                mapControlIcon(mapControls.style.symbolName)
                    .glassSurfaceID("map-style", in: namespace)
            }
            .accessibilityLabel("Map style")
            .accessibilityValue(mapControls.style.title)

            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                    mapControls.toggle3D()
                }
            } label: {
                Text(mapControls.modeTitle)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 44, height: 44)
                    .glassBackground(Circle(), interactive: true)
                    .glassSurfaceID("map-mode", in: namespace)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mapControls.modeToggleAccessibilityLabel)
            .accessibilityValue(mapControls.modeTitle)
            .accessibilityIdentifier("map-mode-toggle")

            Button {
                model.recenterOnUser()
            } label: {
                mapControlIcon(model.displayedUserCoordinate != nil ? "location.fill" : "location")
                    .glassSurfaceID("map-location", in: namespace)
            }
            .buttonStyle(.plain)
            .disabled(model.displayedUserCoordinate == nil)
            .accessibilityLabel("Recenter on my location")
            .accessibilityIdentifier("map-recenter-user")

        }
    }

    private func mapControlIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.caption.weight(.semibold))
            .frame(width: 44, height: 44)
            .glassBackground(Circle(), interactive: true)
            .contentShape(Circle())
    }
}

// MARK: - Previews

#Preview("Live map") {
    MapScreen(model: AppModel(preview: true))
}

#Preview("Map glass controls – light") {
    MapScreen(model: AppModel(preview: true))
        .preferredColorScheme(.light)
}

#Preview("Map glass controls – dark") {
    MapScreen(model: AppModel(preview: true))
        .preferredColorScheme(.dark)
}

#Preview("Map glass controls – large text") {
    MapScreen(model: AppModel(preview: true))
        .dynamicTypeSize(.accessibility2)
}

#Preview("Map glass controls – Reduce Transparency") {
    MapScreen(model: AppModel(preview: true))
        .environment(\.glassReduceTransparencyForced, true)
}

#Preview("Map glass controls – iOS 17 material fallback") {
    MapScreen(model: AppModel(preview: true))
        .environment(\.glassFallbackForced, true)
}

#Preview("Directions") {
    DirectionsView(model: AppModel(preview: true))
}
