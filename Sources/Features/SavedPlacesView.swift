import SwiftUI

/// Compact shortcuts to the saved places, shown on the empty map card and in
/// the search screen.
struct SavedPlaceChips: View {
    @Bindable var model: AppModel

    var body: some View {
        if !model.savedPlaces.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.savedPlaces) { place in
                        Button {
                            model.route(to: place)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "bookmark.fill")
                                    .font(.caption2)
                                Text(place.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Route to \(place.name)")
                    }
                }
            }
        }
    }
}

/// Full saved-place management: route, rename, reorder and delete.
struct SavedPlacesView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: SavedPlace?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.savedPlaces.isEmpty {
                    ContentUnavailableView(
                        "No saved places",
                        systemImage: "bookmark",
                        description: Text("Search for a place and tap the bookmark to keep it here.")
                    )
                } else {
                    List {
                        Section {
                            ForEach(model.savedPlaces) { place in
                                row(place)
                            }
                            .onMove { source, destination in
                                model.moveSavedPlaces(from: source, to: destination)
                            }
                            .onDelete { offsets in
                                for index in offsets {
                                    guard model.savedPlaces.indices.contains(index) else { continue }
                                    model.deleteSavedPlace(id: model.savedPlaces[index].id)
                                }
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
                    if !model.savedPlaces.isEmpty {
                        EditButton()
                    }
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
        }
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
    }
}

#Preview("Saved places") {
    SavedPlacesView(model: AppModel(preview: true))
}
