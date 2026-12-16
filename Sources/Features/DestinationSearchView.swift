import SwiftUI

/// A plain map-style destination search. The user types a place or address,
/// picks a result, and lands on a place card with a single "Directions" button.
struct DestinationSearchView: View {
    @Bindable var model: AppModel
    @State private var search: PlaceSearchModel
    @State private var query = ""
    @State private var isResolving = false
    @State private var resolveFailed = false
    @FocusState private var searchFocused: Bool

    init(model: AppModel) {
        self.model = model
        _search = State(initialValue: PlaceSearchModel(store: model.store))
        _query = State(initialValue: ProcessInfo.processInfo.environment["DEMO_QUERY"] ?? "")
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar

                if trimmedQuery.count < 2 {
                    idleContent
                } else {
                    resultsContent
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.closeSearch() }
                }
            }
        }
        .onAppear {
            if !query.isEmpty {
                search.update(query: query, near: model.userCoordinate)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                searchFocused = true
            }
        }
        .onChange(of: query) { _, newValue in
            resolveFailed = false
            search.update(query: newValue, near: model.userCoordinate)
        }
    }

    // MARK: - Search field

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Search places or addresses", text: $query)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit { chooseFirstSuggestion() }

            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: - Content

    private var idleContent: some View {
        ContentUnavailableView(
            "Search any destination",
            systemImage: "mappin.and.ellipse",
            description: Text("Type a street, landmark, station or neighbourhood in Naples.")
        )
        .frame(maxHeight: .infinity)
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
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    // MARK: - Selection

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
                model.selectPlace(place)
            } else {
                isResolving = false
                resolveFailed = true
            }
        }
    }
}
