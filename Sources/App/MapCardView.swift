import SwiftUI
import UIKit
import CoreLocation

/// The single search / destination / journey card over the map. In compact
/// layouts it is the content of the bottom sheet; in regular or landscape
/// layouts the same content is shown as a side sheet.
struct MapCardView: View {
    @Bindable var model: AppModel
    @Binding var selectedDetent: PresentationDetent
    let isSideSheet: Bool

    @Environment(SearchViewModel.self) private var searchModel
    @Environment(SavedPlacesViewModel.self) private var savedPlacesModel
    @State private var showClearRecentsConfirmation = false
    @State private var showEndTripConfirmation = false
    /// Captured when the card appears; recent ages are static text rather
    /// than a live-updating relative date that ticks every minute.
    @State private var recentAgeReference = Date()
    @State private var showDebugOffers = ProcessInfo.processInfo.environment["DEMO_OFFERS"] == "1"
    @State private var savedEditMode: EditMode = .inactive
    @State private var renaming: SavedPlace?
    @State private var renameText = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Chip label column grows with Dynamic Type so short names are not split
    /// mid-word and longer names wrap cleanly onto a second line.
    @ScaledMetric(relativeTo: .caption2) private var chipLabelWidth: CGFloat = 76

    init(model: AppModel, selectedDetent: Binding<PresentationDetent>, isSideSheet: Bool) {
        _model = Bindable(wrappedValue: model)
        _selectedDetent = selectedDetent
        self.isSideSheet = isSideSheet
    }

    private enum Mode {
        case search
        case place
        case destinationSummary
        case directions
        case trackedLine
    }

    private var mode: Mode {
        if searchModel.isShowingSearch { return .search }
        if model.destinationPlace != nil {
            return model.isShowingDirections ? .directions : .destinationSummary
        }
        if model.searchedPlace != nil { return .place }
        if model.selectedRoute != nil { return .trackedLine }
        return .search
    }

    private var trimmedQuery: String {
        searchModel.trimmedQuery
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { searchModel.query },
            set: { searchModel.query = $0 }
        )
    }

    private var savedListBinding: Binding<Bool> {
        Binding(
            get: { savedPlacesModel.isShowingList },
            set: { savedPlacesModel.isShowingList = $0 }
        )
    }

    var body: some View {
        Group {
            switch mode {
            case .search:
                searchCard
            case .place:
                placeCard
            case .destinationSummary:
                destinationCard
            case .directions:
                DirectionsView(model: model)
            case .trackedLine:
                trackedCard
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if isSideSheet {
                Color.clear
            } else if #available(iOS 26.0, *) {
                // Let the system sheet's Liquid Glass material show through;
                // both lists already hide their scroll content background.
                Color.clear
            } else {
                Color(.systemBackground)
            }
        }
        .sheet(isPresented: $model.isShowingPicker) {
            LinePickerView(model: model, store: model.store)
        }
        .sheet(isPresented: savedListBinding) {
            SavedPlacesView(model: model)
        }
        .sheet(item: placeNameBinding) { place in
            NameSavedPlaceSheet(
                fallbackName: SavedPlaceName.fallback(
                    placeName: place.name,
                    addressLine: place.subtitle
                ),
                onSave: { savedPlacesModel.commitPendingName(entered: $0) },
                onSkip: { savedPlacesModel.skipPendingName() }
            )
        }
        .sheet(isPresented: $showDebugOffers) {
            if let index = model.debugDestinationIndex {
                NavigationStack {
                    OffersView(model: model, destinationStopIndex: index)
                }
            }
        }
        .confirmationDialog(
            savedPlacesModel.pendingRemoval?.title ?? String(localized: "Remove saved place?"),
            isPresented: savedRemovalBinding,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                savedPlacesModel.confirmPendingRemoval()
            }
            Button("Cancel", role: .cancel) {
                savedPlacesModel.cancelPendingRemoval()
            }
        }
        .alert("End this trip?", isPresented: $showEndTripConfirmation) {
            Button("End anyway", role: .destructive) {
                model.endTrip()
            }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("You haven't arrived yet. Navigation and reminders will stop.")
        }
        .alert("Rename saved place", isPresented: renamingBinding) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let renaming {
                    savedPlacesModel.rename(id: renaming.id, to: renameText)
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) {
                renaming = nil
            }
        } message: {
            Text("Use a short name you will recognise on the map.")
        }
        .onAppear {
            recentAgeReference = Date()
            searchModel.refreshRecents()
            if !searchModel.query.isEmpty {
                searchModel.updateSuggestions(near: model.userCoordinate)
            }
            if model.isShowingDirections {
                setDetent(.large)
            } else if searchModel.isShowingSearch {
                focusSearch(after: 350)
            }
        }
        .onChange(of: searchModel.query) { _, newValue in
            searchModel.resolveFailed = false
            searchModel.updateSuggestions(near: model.userCoordinate)
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                setDetent(.large)
            }
        }
        .onChange(of: searchModel.isShowingSearch) { _, isShowing in
            if isShowing {
                setDetent(.large)
                focusSearch(after: 350)
            } else if !searchModel.query.isEmpty {
                searchModel.resetQuery(near: model.userCoordinate)
                searchFocused = false
            }
        }
        .onChange(of: model.isShowingDirections) { _, isShowing in
            if isShowing {
                setDetent(.large)
            } else {
                setDetent(.medium)
            }
        }
    }

    // MARK: - Sheet helpers

    private var placeNameBinding: Binding<RoutePlace?> {
        Binding(
            get: { savedPlacesModel.placePendingName },
            set: { savedPlacesModel.placePendingName = $0 }
        )
    }

    private var savedRemovalBinding: Binding<Bool> {
        Binding(
            get: { !savedPlacesModel.isShowingList && savedPlacesModel.pendingRemoval != nil },
            set: { isPresented in
                if !isPresented { savedPlacesModel.cancelPendingRemoval() }
            }
        )
    }

    private var renamingBinding: Binding<Bool> {
        Binding(
            get: { renaming != nil },
            set: { isPresented in
                if !isPresented { renaming = nil }
            }
        )
    }

    /// Asks before ending a trip that has not arrived yet; a completed trip
    /// can be dismissed immediately.
    private func requestEndTrip() {
        if model.tripHasArrived {
            model.endTrip()
        } else {
            showEndTripConfirmation = true
        }
    }

    private func setDetent(_ detent: PresentationDetent) {
        guard !isSideSheet else { return }
        if reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                selectedDetent = detent
            }
        } else {
            withAnimation(.snappy(duration: 0.28)) {
                selectedDetent = detent
            }
        }
    }

    private func focusSearch(after milliseconds: Int) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(milliseconds))
            searchFocused = true
        }
    }

    private func resetSearch() {
        searchModel.resetQuery(near: model.userCoordinate)
    }

    private func cancelSearch() {
        resetSearch()
        searchFocused = false
        searchModel.close()
        setDetent(.medium)
    }

    // MARK: - Search card

    private var searchCard: some View {
        VStack(spacing: 0) {
            searchBar
            if trimmedQuery.count < 2 {
                idleContent
            } else {
                resultsContent
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Search places or addresses", text: queryBinding)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit { chooseFirstSuggestion() }
                    .padding(.vertical, 8)

                if !searchModel.query.isEmpty {
                    Button {
                        searchModel.query = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, searchModel.query.isEmpty ? 14 : 0)
            .background(
                Color(.secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )

            if searchFocused || !searchModel.query.isEmpty || searchModel.isShowingSearch {
                Button("Cancel") {
                    cancelSearch()
                }
                .font(.subheadline.weight(.medium))
                .frame(minWidth: 44, minHeight: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private var idleContent: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(savedPlacesModel.places) { place in
                            Button {
                                chooseSavedPlace(place)
                            } label: {
                                savedPlaceChip(place)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Directions to \(place.name)")
                        }
                        Button {
                            beginAddingSavedPlace()
                        } label: {
                            addPlaceChip
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Search for a place to save")
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if savedPlacesModel.places.isEmpty && searchModel.recentItems.isEmpty {
                Section {
                    Text("Search for a street, landmark, station or neighbourhood in Naples.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if !savedPlacesModel.places.isEmpty {
                Section {
                    ForEach(savedPlacesModel.places) { place in
                        savedRow(place)
                    }
                    .onMove { source, destination in
                        savedPlacesModel.move(from: source, to: destination)
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { index -> String? in
                            guard savedPlacesModel.places.indices.contains(index) else { return nil }
                            return savedPlacesModel.places[index].id
                        }
                        savedPlacesModel.requestRemoval(ids: ids)
                    }
                } header: {
                    HStack {
                        Text("Saved")
                        Spacer()
                        Button(savedEditMode == .active ? "Done" : "Edit") {
                            withAnimation(reduceMotion ? nil : .default) {
                                savedEditMode = savedEditMode == .active ? .inactive : .active
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(savedEditMode == .active ? "Done editing saved places" : "Edit saved places")
                    }
                }
            }

            if !searchModel.recentItems.isEmpty {
                Section {
                    ForEach(searchModel.recentItems) { recent in
                        Button {
                            chooseRecent(recent)
                        } label: {
                            recentRow(recent)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                searchModel.deleteRecent(id: recent.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Recent")
                        Spacer()
                        Button("Clear") {
                            showClearRecentsConfirmation = true
                        }
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                    }
                }
            }

            Section {
                Button {
                    model.openPicker()
                } label: {
                    Label("Browse bus lines", systemImage: "bus")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .onAppear { recentAgeReference = Date() }
        .environment(\.editMode, $savedEditMode)
        .confirmationDialog(
            "Clear recent searches?",
            isPresented: $showClearRecentsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear", role: .destructive) {
                searchModel.clearRecents()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes your recent searches from this iPhone.")
        }
    }

    private func savedPlaceChip(_ place: SavedPlace) -> some View {
        VStack(spacing: 4) {
            Image(systemName: place.stopID == nil ? "mappin" : "tram.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 56, height: 56)
                .background(Color.accentColor.opacity(0.12), in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
                )
            Text(place.name)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: chipLabelWidth)
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }

    private var addPlaceChip: some View {
        VStack(spacing: 4) {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(Color(.secondarySystemFill), in: Circle())
            Text("Add")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: chipLabelWidth)
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }

    private func savedRow(_ place: SavedPlace) -> some View {
        HStack(spacing: 8) {
            Button {
                chooseSavedPlace(place)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: place.stopID == nil ? "mappin.circle.fill" : "tram.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let subtitle = place.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                renameText = place.name
                renaming = place
            } label: {
                Image(systemName: "pencil")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Rename \(place.name)")
        }
        .contextMenu {
            Button("Rename") {
                renameText = place.name
                renaming = place
            }
            Button("Remove", role: .destructive) {
                savedPlacesModel.requestRemoval(ids: [place.id])
            }
        }
    }

    private func recentRow(_ recent: RecentSearch) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(recent.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                HStack(spacing: 6) {
                    // Stop subtitles are localised at render time so a recent
                    // saved before a language switch follows the new locale.
                    if recent.stopID != nil {
                        Text("Transit stop")
                            .lineLimit(1)
                    } else if let subtitle = recent.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .lineLimit(1)
                    }
                    Text(RecentAgeFormatter.string(for: recent.searchedAt, relativeTo: recentAgeReference))
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var resultsContent: some View {
        if searchModel.isResolving {
            VStack(spacing: 12) {
                ProgressView()
                Text("Locating place…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if searchModel.resolveFailed {
                    Section {
                        Label("That place could not be opened. Try another result.", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if searchModel.suggestions.isEmpty {
                        if searchModel.isSearchingSuggestions {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("Searching…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("No places match “\(trimmedQuery)”.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    ForEach(searchModel.suggestions) { suggestion in
                        HStack(spacing: 8) {
                            Button {
                                choose(suggestion)
                            } label: {
                                suggestionRow(suggestion)
                            }
                            .buttonStyle(.plain)

                            Button {
                                save(suggestion)
                            } label: {
                                Image(systemName: "bookmark")
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Save \(suggestion.title)")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
    }

    private func suggestionRow(_ suggestion: PlaceSuggestion) -> some View {
        HStack(spacing: 12) {
            Image(systemName: suggestion.isTransitStop ? "tram.fill" : "mappin")
                .foregroundStyle(suggestion.isTransitStop ? Color.accentColor : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(suggestion.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                if !suggestion.subtitle.isEmpty {
                    Text(suggestion.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    // MARK: - Search actions

    private func beginAddingSavedPlace() {
        model.openSearch()
        setDetent(.large)
        focusSearch(after: 250)
    }

    private func chooseSavedPlace(_ place: SavedPlace) {
        searchFocused = false
        resetSearch()
        savedEditMode = .inactive
        model.route(to: place)
    }

    private func chooseRecent(_ recent: RecentSearch) {
        searchFocused = false
        resetSearch()
        let place = recent.routePlace(in: model.store)
        searchModel.recordRecent(place)
        model.selectPlace(place)
        setDetent(.medium)
    }

    private func chooseFirstSuggestion() {
        guard let first = searchModel.suggestions.first else { return }
        choose(first)
    }

    private func save(_ suggestion: PlaceSuggestion) {
        guard searchModel.beginResolving() else { return }
        Task { @MainActor in
            if let place = await searchModel.resolve(suggestion) {
                model.selectPlace(place)
                savedPlacesModel.handleBookmark(place)
                resetSearch()
                searchFocused = false
                setDetent(.medium)
            }
            searchModel.finishResolving()
        }
    }

    private func choose(_ suggestion: PlaceSuggestion) {
        guard searchModel.beginResolving() else { return }
        searchFocused = false

        Task { @MainActor in
            if let place = await searchModel.resolve(suggestion) {
                searchModel.recordRecent(place)
                resetSearch()
                searchFocused = false
                model.selectPlace(place)
                setDetent(.medium)
                searchModel.finishResolving()
            } else {
                searchModel.finishResolving(failed: true)
            }
        }
    }

    // MARK: - Searched place (pop-up with Directions)

    private var placeCard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.green)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.searchedPlace?.name ?? "Destination")
                            .font(.title3.weight(.bold))
                            .lineLimit(2)
                        if let subtitle = model.searchedPlace?.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if let walk = model.searchedPlaceWalkText {
                            Text(walk)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("place-walk")
                        }
                    }

                    Spacer(minLength: 4)

                    if let place = model.searchedPlace {
                        Button {
                            savedPlacesModel.handleBookmark(place)
                        } label: {
                            Image(systemName: savedPlacesModel.isSaved(place) ? "bookmark.fill" : "bookmark")
                                .font(.title3)
                                .foregroundStyle(savedPlacesModel.isSaved(place) ? Color.accentColor : .secondary)
                                .frame(width: GlassButtonMetrics.circleIconSize, height: GlassButtonMetrics.circleIconSize)
                        }
                        .glassCircleButtonStyle(enabled: !isSideSheet)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(
                            savedPlacesModel.isSaved(place)
                                ? String(localized: "Remove saved place")
                                : String(localized: "Save place")
                        )
                    }

                    Button {
                        model.clearDestination()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: GlassButtonMetrics.circleIconSize, height: GlassButtonMetrics.circleIconSize)
                    }
                    .glassCircleButtonStyle(enabled: !isSideSheet)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Clear destination")
                }

                Button {
                    model.startDirections()
                } label: {
                    Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .glassProminentButtonStyle(enabled: !isSideSheet)
                .controlSize(.large)
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Destination / directions summary

    private var destinationCard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.green)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.destinationName ?? "Destination")
                            .font(.headline)
                            .lineLimit(2)
                        if let subtitle = model.destinationPlace?.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if let place = model.destinationPlace {
                        Button {
                            savedPlacesModel.handleBookmark(place)
                        } label: {
                            Image(systemName: savedPlacesModel.isSaved(place) ? "bookmark.fill" : "bookmark")
                                .font(.title3)
                                .foregroundStyle(savedPlacesModel.isSaved(place) ? Color.accentColor : .secondary)
                                .frame(width: GlassButtonMetrics.circleIconSize, height: GlassButtonMetrics.circleIconSize)
                        }
                        .glassCircleButtonStyle(enabled: !isSideSheet)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(
                            savedPlacesModel.isSaved(place)
                                ? String(localized: "Remove saved place")
                                : String(localized: "Save place")
                        )
                    }

                    Button {
                        model.clearDestination()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: GlassButtonMetrics.circleIconSize, height: GlassButtonMetrics.circleIconSize)
                    }
                    .glassCircleButtonStyle(enabled: !isSideSheet)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Clear destination")
                }

                if model.isRiding, model.navigationInstruction != nil {
                    TripNavigationCard(model: model, onEndTrip: requestEndTrip)
                }

                TravelModePicker(selection: model.directionsMode) { mode in
                    model.setDirectionsMode(mode)
                }

                if model.isPlanningDirections {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Finding the best routes…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if let error = model.directionsError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if model.directionsMode == .transit, let journey = model.bestTransitJourney {
                    Button {
                        model.openDirections()
                    } label: {
                        journeySummary(journey)
                    }
                    .buttonStyle(.plain)
                } else if let plan = model.bestRoutePlan {
                    Button {
                        model.openDirections()
                    } label: {
                        routeSummary(plan)
                    }
                    .buttonStyle(.plain)
                }

                if model.isRiding,
                   model.navigationInstruction == nil,
                   model.selectedJourney == nil,
                   let stops = model.focusedStopsAway {
                    Text(stops == 0
                         ? "At your stop — get off here"
                         : "\(stops) stop\(stops == 1 ? "" : "s") to \(model.selectedStop?.name ?? String(localized: "your stop"))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }

                HStack(spacing: 10) {
                    Button {
                        model.openDirections()
                    } label: {
                        Label("All directions", systemImage: "list.bullet")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)

                    if model.isRiding {
                        if model.navigationInstruction == nil {
                            Button {
                                requestEndTrip()
                            } label: {
                                Label("End trip", systemImage: "stop.fill")
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .accessibilityIdentifier("trip-end-button")
                        }
                    } else if model.canFollowTrip || model.canFollowLiveBus {
                        Button {
                            model.startTrip()
                        } label: {
                            Label("Start trip", systemImage: "location.fill")
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(.accentColor)
                        .accessibilityIdentifier("trip-start-button")
                    }
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func journeySummary(_ journey: TransitJourney) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(journey.totalText)
                    .font(.title3.weight(.bold))

                if journey.isFastest {
                    Text("FASTEST")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.13), in: Capsule())
                } else if RouteOptionOrder.isShownAsSuggested(journey, in: model.transitJourneys) {
                    Text("SUGGESTED")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.13), in: Capsule())
                }

                Spacer(minLength: 4)

                Text("\(Self.timeFormatter.string(from: journey.departure)) → \(Self.timeFormatter.string(from: journey.arrival))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                ForEach(journey.rideLegs) { leg in
                    let isFocused = model.focusedLegID == leg.id
                    Text("\(leg.mode?.emoji ?? "🚌") \(leg.routeShortName ?? "?")")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(routeColor(for: leg).opacity(isFocused ? 0.24 : 0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(routeColor(for: leg).opacity(isFocused ? 0.9 : 0), lineWidth: 1.5)
                        )
                    if leg.id != journey.rideLegs.last?.id {
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Text("· \(journey.walkMinutes) min walk")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if model.isRiding,
               let progress = model.tripProgress,
               model.selectedJourney?.id == journey.id {
                HStack(spacing: 6) {
                    Image(systemName: progress.phase.symbol)
                    Text(progress.phase.title)
                    Text("· leg \(progress.rideIndex + 1) of \(journey.rideLegs.count)")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
            }

            if let live = model.liveArrival(forJourney: journey) {
                Text("LIVE \(live.routeShortName) · vehicle \(live.vehicleLabel ?? "—") in \(live.minutes) min at \(live.boardingStopName)")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if let stopsAway = live.stopsAway {
                        Text(stopsAway == 0
                             ? "At your stop"
                             : "\(stopsAway) stop\(stopsAway == 1 ? "" : "s") away")
                    }
                    if let leaveIn = live.leaveInMinutes {
                        Text(leaveIn <= 0 ? "Leave now" : "Leave in \(leaveIn) min")
                            .foregroundStyle(leaveIn <= 0 ? Color.orange : Color.secondary)
                    }
                }
                .font(.caption2.weight(.semibold))
            } else if let ride = journey.primaryRide, let departure = ride.departure {
                Text("Board at \(Self.timeFormatter.string(from: departure)) · \(boardingName(ride))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if model.isLoadingWalkingRoutes {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Finding walking routes…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func routeSummary(_ plan: RoutePlan) -> some View {
        HStack(spacing: 10) {
            Image(systemName: model.directionsMode.symbol)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(plan.durationText)
                    .font(.title3.weight(.bold))
                Text("\(plan.distanceText) · \(model.directionsMode.title)\(plan.isEstimate ? " estimate" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func boardingName(_ leg: TransitJourneyLeg) -> String {
        guard let index = leg.boardingStopIndex,
              let stop = model.store.stop(at: index) else { return "the stop" }
        return stop.name
    }

    private func routeColor(for leg: TransitJourneyLeg) -> Color {
        RouteColor.forRouteIndex(leg.routeIndex, store: model.store)?.color ?? .accentColor
    }

    // MARK: - Tracked line

    private var trackedCard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    routeBadge

                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.selectedRoute?.longName.isEmpty == false
                             ? model.selectedRoute?.longName ?? ""
                             : model.selectedRoute?.shortName ?? "")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)

                        if let direction = model.selectedDirection {
                            Text("→ \(direction.headsign)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if let destination = model.trackedDestination {
                            Text("Destination: \(destination.name)")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }

                    Spacer(minLength: 0)

                    Button("Change") { model.openSearch() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .frame(minWidth: 44, minHeight: 44)
                }

                if let stop = model.selectedStop, !model.isRiding {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Waiting at \(stop.name)")
                            .font(.caption)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        if let next = model.nextArrivalDate {
                            Text("\(Self.timeFormatter.string(from: next)) · in \(model.nextArrivalMinutes ?? 0) min")
                                .font(.caption.weight(.semibold))
                        } else {
                            Text("No more trips today")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if model.isRiding, model.navigationInstruction != nil {
                    TripNavigationCard(model: model, onEndTrip: requestEndTrip)
                }

                if model.isRiding,
                   model.navigationInstruction == nil,
                   let destination = model.trackedDestination {
                    Text("On board → \(destination.name)")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if model.isRiding,
                   model.navigationInstruction == nil,
                   let progress = model.rideProgress {
                    Text(progress.stopsRemaining == 0
                         ? "You're at your stop — get off here"
                         : "Get off in \(progress.stopsRemaining) stop\(progress.stopsRemaining == 1 ? "" : "s") · about \(progress.minutesRemaining ?? 0) min")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                    if let next = progress.nextStopName, progress.stopsRemaining > 0 {
                        Text("Next stop: \(next)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else if model.isRiding,
                          model.navigationInstruction == nil,
                          model.selectedJourney == nil,
                          let stops = model.focusedStopsAway {
                    Text(stops == 0
                         ? "At your stop — get off here"
                         : "\(stops) stop\(stops == 1 ? "" : "s") to \(model.selectedStop?.name ?? String(localized: "your stop"))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }

                HStack(spacing: 6) {
                    if showsLiveVehicles {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("LIVE")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                    }
                    Text(feedLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if showsLiveVehicles {
                    Text("Live GPS: ANM, published by BusOne Proxy")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                if model.isRiding {
                    Text("Riding — the map is following your vehicle.")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if model.isWaiting {
                    Text(model.avatarTired
                         ? "Still waiting… your avatar is getting sleepy 😴"
                         : "Waiting at the stop…")
                        .font(.caption)
                        .foregroundStyle(model.avatarTired ? .orange : .secondary)
                }

                HStack(spacing: 10) {
                    if model.isRiding {
                        if model.navigationInstruction == nil {
                            Button("End trip") {
                                requestEndTrip()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("trip-end-button")
                        }
                    } else {
                        Button(model.isWaiting ? "Stop waiting" : "I'm waiting") {
                            model.toggleWaiting()
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .frame(minHeight: 44)

                        Button("Start trip") {
                            model.startTrip()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(model.vehicles.isEmpty)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("trip-start-button")
                    }
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var routeBadge: some View {
        VStack(spacing: 2) {
            Text(model.selectedRoute?.mode.emoji ?? "🚌")
                .font(.title3)
            Text(model.selectedRoute?.shortName ?? "")
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: 54, height: 54)
        .background(badgeColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var badgeColor: Color {
        RouteColor.forRoute(model.selectedRoute).color
    }

    private var feedLine: String {
        let count = model.vehicles.count
        let noun = count == 1 ? "bus" : "buses"
        switch model.feedStatus {
        case .live(let date):
            let liveCount = model.vehicles.filter(\.isRealtime).count
            if liveCount == 0 {
                if count > 0 {
                    return "No ANM bus reporting · \(count) \(noun) on timetable estimate"
                }
                return "No ANM bus is reporting on this line right now"
            }
            let age = max(0, Int(Date().timeIntervalSince(date)))
            let liveNoun = liveCount == 1 ? "bus" : "buses"
            return "\(liveCount) \(liveNoun) · updated \(age)s ago"
        case .connecting:
            return "Connecting to live ANM GPS…"
        case .error:
            return "\(count) \(noun) · live GPS unavailable, timetable estimate"
        case .timetable:
            if count == 0 {
                return "No scheduled buses on this line right now"
            }
            return "\(count) \(noun) · timetable estimate"
        case .none:
            return ""
        }
    }

    private var showsLiveVehicles: Bool {
        model.isLive && model.vehicles.contains(where: { $0.isRealtime })
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = TimeZone(identifier: "Europe/Rome")
        return formatter
    }()
}
