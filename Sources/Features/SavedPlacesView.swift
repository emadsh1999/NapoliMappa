import SwiftUI

/// Full saved-place management: route, rename, reorder and delete.
struct SavedPlacesView: View {
    var model: AppModel
    @Environment(SavedPlacesViewModel.self) private var savedPlacesModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: SavedPlace?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            Group {
                if savedPlacesModel.places.isEmpty {
                    ContentUnavailableView(
                        "No saved places",
                        systemImage: "bookmark",
                        description: Text("Search for a place and tap the bookmark to keep it here.")
                    )
                } else {
                    List {
                        Section {
                            ForEach(savedPlacesModel.places) { place in
                                row(place)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) {
                                            savedPlacesModel.requestRemoval(ids: [place.id])
                                        } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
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
                        } footer: {
                            Text("Tap a place to get directions. Use Edit to reorder, or swipe to delete.")
                        }
                    }
                }
            }
            .navigationTitle("Saved places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !savedPlacesModel.places.isEmpty {
                        EditButton()
                    }
                }
            }
            .confirmationDialog(
                savedPlacesModel.pendingRemoval?.title ?? String(localized: "Remove saved place?"),
                isPresented: removalBinding,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    savedPlacesModel.confirmPendingRemoval()
                }
                Button("Cancel", role: .cancel) {
                    savedPlacesModel.cancelPendingRemoval()
                }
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
        }
    }

    private var removalBinding: Binding<Bool> {
        Binding(
            get: { savedPlacesModel.isShowingList && savedPlacesModel.pendingRemoval != nil },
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

    private func row(_ place: SavedPlace) -> some View {
        HStack(spacing: 12) {
            Button {
                model.route(to: place)
                dismiss()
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                renameText = place.name
                renaming = place
            } label: {
                Image(systemName: "pencil")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Rename \(place.name)")
        }
        .padding(.vertical, 2)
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
}

/// Optional name for a place that is about to be saved. Skip, and Save with
/// an empty field, both keep the place's own name.
struct NameSavedPlaceSheet: View {
    let fallbackName: String
    let onSave: (String) -> Void
    let onSkip: () -> Void
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Name this place")
                .font(.title3.weight(.bold))
            Text("Leave it blank to keep “\(fallbackName)”.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.done)
                .onSubmit { onSave(name) }

            HStack(spacing: 8) {
                ForEach(SavedPlaceName.suggestions, id: \.self) { suggestion in
                    Button(suggestion) {
                        name = suggestion
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                }
            }

            HStack(spacing: 12) {
                Button("Skip") { onSkip() }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.bordered)
                Button("Save") { onSave(name) }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .presentationDetents([.height(320)])
        .presentationDragIndicator(.visible)
    }
}

#Preview("Saved places") {
    let model = AppModel(preview: true)
    SavedPlacesView(model: model)
        .environment(model.savedPlacesModel)
}
