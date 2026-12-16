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

    @State private var search: PlaceSearchModel
    @State private var query = ""
    @State private var isResolving = false
    @State private var resolveFailed = false
    @State private var showClearRecentsConfirmation = false
    @State private var showDebugOffers = ProcessInfo.processInfo.environment["DEMO_OFFERS"] == "1"
    @State private var savedEditMode: EditMode = .inactive
    @State private var renaming: SavedPlace?
    @State private var renameText = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, selectedDetent: Binding<PresentationDetent>, isSideSheet: Bool) {
        _model = Bindable(wrappedValue: model)
        _selectedDetent = selectedDetent
        self.isSideSheet = isSideSheet
        _search = State(initialValue: PlaceSearchModel(store: model.store))
        _query = State(initialValue: ProcessInfo.processInfo.environment["DEMO_QUERY"] ?? "")
    }

    private enum Mode {
        case search
        case place
        case destinationSummary
        case directions
        case trackedLine
    }

    private var mode: Mode {
        if model.isShowingSearch { return .search }
        if model.destinationPlace != nil {
            return model.isShowingDirections ? .directions : .destinationSummary
        }
        if model.searchedPlace != nil { return .place }
        if model.selectedRoute != nil { return .trackedLine }
        return .search
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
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
        .background(isSideSheet ? Color.clear : Color(.systemBackground))
        .sheet(isPresented: $model.isShowingPicker) {
            LinePickerView(model: model, store: model.store)
        }
        .sheet(isPresented: $model.isShowingSavedPlaces) {
            SavedPlacesView(model: model)
        }
        .sheet(isPresented: $model.isShowingSettings) {
            SettingsView(model: model)
        }
        .sheet(item: placeNameBinding) { place in
            NameSavedPlaceSheet(
                fallbackName: SavedPlaceName.fallback(
                    placeName: place.name,
                    addressLine: place.subtitle
                ),
                onSave: { model.commitPendingPlaceName(entered: $0) },
                onSkip: { model.skipPendingPlaceName() }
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
            model.pendingSavedPlaceRemoval?.title ?? "Remove saved place?",
            isPresented: savedRemovalBinding,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                model.confirmPendingSavedPlaceRemoval()
            }
            Button("Cancel", role: .cancel) {
                model.cancelPendingSavedPlaceRemoval()
            }
        }
        .alert("Rename saved place", isPresented: renamingBinding) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let renaming {
                    model.renameSavedPlace(id: renaming.id, to: renameText)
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
            model.refreshRecentSearches()
            if !query.isEmpty {
                search.update(query: query, near: model.userCoordinate)
            }
            if model.isShowingDirections {
                setDetent(.large)
            } else if model.isShowingSearch {
                focusSearch(after: 350)
            }
        }
        .onChange(of: query) { _, newValue in
            resolveFailed = false
            search.update(query: newValue, near: model.userCoordinate)
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                setDetent(.large)
            }
        }
        .onChange(of: model.isShowingSearch) { _, isShowing in
            if isShowing {
                setDetent(.large)
                focusSearch(after: 350)
            } else if !query.isEmpty {
                query = ""
                search.update(query: "", near: model.userCoordinate)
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
            get: { model.placePendingName },
            set: { model.placePendingName = $0 }
        )
    }

    private var savedRemovalBinding: Binding<Bool> {
        Binding(
            get: { !model.isShowingSavedPlaces && model.pendingSavedPlaceRemoval != nil },
            set: { isPresented in
                if !isPresented { model.cancelPendingSavedPlaceRemoval() }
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
        query = ""
        search.update(query: "", near: model.userCoordinate)
    }

    private func cancelSearch() {
        resetSearch()
        isResolving = false
        resolveFailed = false
        searchFocused = false
        model.closeSearch()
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

                TextField("Search places or addresses", text: $query)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit { chooseFirstSuggestion() }
                    .padding(.vertical, 8)

                if !query.isEmpty {
                    Button {
                        query = ""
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
            .padding(.trailing, query.isEmpty ? 14 : 0)
            .background(
                Color(.secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )

            if searchFocused || !query.isEmpty || model.isShowingSearch {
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
                        ForEach(model.savedPlaces) { place in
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

            if model.savedPlaces.isEmpty && model.recentSearchItems.isEmpty {
                Section {
                    Text("Search for a street, landmark, station or neighbourhood in Naples.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if !model.savedPlaces.isEmpty {
                Section {
                    ForEach(model.savedPlaces) { place in
                        savedRow(place)
                    }
                    .onMove { source, destination in
                        model.moveSavedPlaces(from: source, to: destination)
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { index -> String? in
                            guard model.savedPlaces.indices.contains(index) else { return nil }
                            return model.savedPlaces[index].id
                        }
                        model.requestDeleteSavedPlaces(ids: ids)
                    }
                } header: {
                    HStack {
                        Text("Saved")
                        Spacer()
                        Button(savedEditMode == .active ? "Done" : "Edit") {
                            withAnimation {
                                savedEditMode = savedEditMode == .active ? .inactive : .active
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(savedEditMode == .active ? "Done editing saved places" : "Edit saved places")
                    }
                }
            }

            if !model.recentSearchItems.isEmpty {
                Section {
                    ForEach(model.recentSearchItems) { recent in
                        Button {
                            chooseRecent(recent)
                        } label: {
                            recentRow(recent)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                model.deleteRecentSearch(id: recent.id)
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
        .environment(\.editMode, $savedEditMode)
        .confirmationDialog(
            "Clear recent searches?",
            isPresented: $showClearRecentsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear", role: .destructive) {
                model.clearRecentSearches()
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
                .lineLimit(1)
                .frame(width: 72)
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
                .frame(width: 72)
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
                model.requestDeleteSavedPlaces(ids: [place.id])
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
                    if let subtitle = recent.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .lineLimit(1)
                    }
                    Text(recent.searchedAt, style: .relative)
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
        if isResolving {
            VStack(spacing: 12) {
                ProgressView()
                Text("Locating place…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if resolveFailed {
                    Section {
                        Label("That place could not be opened. Try another result.", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if search.suggestions.isEmpty {
                        if search.isSearching {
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

                    ForEach(search.suggestions) { suggestion in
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
        model.chooseRecentSearch(recent)
        setDetent(.medium)
    }

    private func chooseFirstSuggestion() {
        guard let first = search.suggestions.first else { return }
        choose(first)
    }

    private func save(_ suggestion: PlaceSuggestion) {
        guard !isResolving else { return }
        isResolving = true
        Task { @MainActor in
            if let place = await search.resolve(suggestion) {
                model.selectPlace(place)
                model.handleBookmark(place)
                resetSearch()
                searchFocused = false
                setDetent(.medium)
            }
            isResolving = false
        }
    }

    private func choose(_ suggestion: PlaceSuggestion) {
        guard !isResolving else { return }
        isResolving = true
        resolveFailed = false
        searchFocused = false

        Task { @MainActor in
            if let place = await search.resolve(suggestion) {
                model.recordRecentSearch(for: place)
                resetSearch()
                searchFocused = false
                model.selectPlace(place)
                setDetent(.medium)
            } else {
                isResolving = false
                resolveFailed = true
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
                    }

                    Spacer(minLength: 4)

                    if let place = model.searchedPlace {
                        Button {
                            model.handleBookmark(place)
                        } label: {
                            Image(systemName: model.isSaved(place) ? "bookmark.fill" : "bookmark")
                                .font(.title3)
                                .foregroundStyle(model.isSaved(place) ? Color.accentColor : .secondary)
                                .frame(width: GlassButtonMetrics.circleIconSize, height: GlassButtonMetrics.circleIconSize)
                        }
                        .glassCircleButtonStyle(enabled: !isSideSheet)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(model.isSaved(place) ? "Remove saved place" : "Save place")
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
                            model.handleBookmark(place)
                        } label: {
                            Image(systemName: model.isSaved(place) ? "bookmark.fill" : "bookmark")
                                .font(.title3)
                                .foregroundStyle(model.isSaved(place) ? Color.accentColor : .secondary)
                                .frame(width: GlassButtonMetrics.circleIconSize, height: GlassButtonMetrics.circleIconSize)
                        }
                        .glassCircleButtonStyle(enabled: !isSideSheet)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(model.isSaved(place) ? "Remove saved place" : "Save place")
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

                if model.isRiding, let progress = model.rideProgress {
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
                } else if model.isRiding, model.selectedJourney == nil, let stops = model.focusedStopsAway {
                    Text(stops == 0
                         ? "At your stop — get off here"
                         : "\(stops) stop\(stops == 1 ? "" : "s") to \(model.selectedStop?.name ?? "your stop")")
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

                    if model.canFollowTrip || model.isRiding {
                        Button {
                            model.toggleRiding()
                        } label: {
                            Label(
                                model.isRiding
                                    ? "Stop following"
                                    : (model.canFollowLiveBus ? "Follow bus" : "Follow trip"),
                                systemImage: model.isRiding ? "stop.fill" : "location.fill"
                            )
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(model.isRiding ? .red : .accentColor)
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
                }
                if journey.isRecommended {
                    Text("BEST FOR YOU")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.13), in: Capsule())
                    if let reason = journey.personalisationReason,
                       reason != "Fastest" {
                        Text(reason.uppercased())
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.blue.opacity(0.13), in: Capsule())
                    }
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

                if model.isRiding, let destination = model.trackedDestination {
                    Text("On board → \(destination.name)")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if model.isRiding, let progress = model.rideProgress {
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
                } else if model.isRiding, model.selectedJourney == nil, let stops = model.focusedStopsAway {
                    Text(stops == 0
                         ? "At your stop — get off here"
                         : "\(stops) stop\(stops == 1 ? "" : "s") to \(model.selectedStop?.name ?? "your stop")")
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
                        Button("Get off") {
                            model.toggleRiding()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .frame(minHeight: 44)
                    } else {
                        Button(model.isWaiting ? "Stop waiting" : "I'm waiting") {
                            model.toggleWaiting()
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .frame(minHeight: 44)

                        Button("Board") {
                            model.toggleRiding()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(model.vehicles.isEmpty)
                        .frame(minHeight: 44)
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
            if count == 0 {
                return "No ANM bus is reporting on this line right now"
            }
            let age = max(0, Int(Date().timeIntervalSince(date)))
            return "\(count) \(noun) · updated \(age)s ago"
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
