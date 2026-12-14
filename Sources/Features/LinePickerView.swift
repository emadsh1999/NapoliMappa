import SwiftUI

struct LinePickerView: View {
    @ObservedObject var model: AppModel
    let store: TransitStore

    @State private var query = ""

    private let modeOrder: [TransitMode] = [.bus, .trolleybus, .tram]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Live GPS comes from ANM surface buses. Lines without a live feed show timetable estimates.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(modeOrder, id: \.self) { mode in
                    let items = routeIndices(for: mode)
                    if !items.isEmpty {
                        Section(mode.displayName) {
                            ForEach(items, id: \.self) { index in
                                NavigationLink {
                                    RouteDetailView(model: model, store: store, routeIndex: index)
                                } label: {
                                    routeRow(index: index)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Line or destination")
            .navigationTitle("Lines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { model.isShowingPicker = false }
                }
            }
        }
    }

    private var todayMask: Int { TransitClock.dayMask() }

    private func routeIndices(for mode: TransitMode) -> [Int] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.routes.indices
            .filter { index in
                let route = store.routes[index]
                guard route.mode == mode else { return false }
                guard store.serviceMask(routeIndex: index) & todayMask != 0 else { return false }
                guard !needle.isEmpty else { return true }
                return route.shortName.lowercased().contains(needle)
                    || route.longName.lowercased().contains(needle)
            }
            .sorted {
                store.routes[$0].shortName.localizedStandardCompare(store.routes[$1].shortName) == .orderedAscending
            }
    }

    private func routeRow(index: Int) -> some View {
        let route = store.routes[index]
        return HStack(spacing: 12) {
            Text(route.shortName)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 44, minHeight: 32)
                .padding(.horizontal, 6)
                .background(badgeColor(for: route).opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(route.longName.isEmpty ? route.shortName : route.longName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text("\(route.mode.emoji) \(route.mode.displayName)" + (route.agency.map { " · \($0)" } ?? ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func badgeColor(for route: TransitRoute) -> Color {
        guard let hex = route.colorHex, !hex.isEmpty, hex.uppercased() != "FFFFFF" else {
            return .accentColor
        }
        return Color(hex: hex) ?? .accentColor
    }
}

struct RouteDetailView: View {
    @ObservedObject var model: AppModel
    let store: TransitStore
    let routeIndex: Int

    @State private var selectedDirectionID: String
    @State private var selectedStopIndex: Int?

    init(model: AppModel, store: TransitStore, routeIndex: Int) {
        _model = ObservedObject(wrappedValue: model)
        self.store = store
        self.routeIndex = routeIndex
        let directions = store.directions(for: routeIndex)
        _selectedDirectionID = State(initialValue: directions.first?.id ?? "")
        _selectedStopIndex = State(initialValue: nil)
    }

    private var directions: [RouteDirection] {
        store.directions(for: routeIndex)
    }

    private var currentDirection: RouteDirection? {
        directions.first { $0.id == selectedDirectionID } ?? directions.first
    }

    private var route: TransitRoute? {
        store.route(at: routeIndex)
    }

    var body: some View {
        List {
            Section {
                if directions.count > 1 {
                    Picker("Direction", selection: $selectedDirectionID) {
                        ForEach(directions) { direction in
                            Text(direction.headsign).tag(direction.id)
                        }
                    }
                    .pickerStyle(.menu)
                } else if let direction = currentDirection {
                    LabeledContent("Direction", value: direction.headsign)
                }
            }

            if let direction = currentDirection {
                Section("Stops — pick where you'll wait") {
                    ForEach(Array(direction.stopIndices.enumerated()), id: \.offset) { _, stopIndex in
                        stopRow(stopIndex: stopIndex)
                    }
                }
            } else {
                Section {
                    Text("No trips scheduled for this line today.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(route?.shortName ?? "Line")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button {
                applySelection()
            } label: {
                Text("Track this line")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(selectedStopIndex == nil)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
        }
        .onAppear {
            if selectedStopIndex == nil {
                selectedStopIndex = defaultStopIndex(in: currentDirection)
            }
        }
        .onChange(of: selectedDirectionID) { _, _ in
            selectedStopIndex = defaultStopIndex(in: currentDirection)
        }
    }

    private func stopRow(stopIndex: Int) -> some View {
        let stop = store.stop(at: stopIndex)
        let isSelected = selectedStopIndex == stopIndex

        return Button {
            selectedStopIndex = stopIndex
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stop?.name ?? "Stop")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Text(arrivalText(for: stopIndex))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
        }
    }

    private func arrivalText(for stopIndex: Int) -> String {
        let now = Date()
        let mask = TransitClock.dayMask(for: now)
        let seconds = TransitClock.secondsSinceMidnight(now)
        guard let direction = currentDirection,
              let next = store.nextArrival(
                  routeIndex: routeIndex,
                  direction: direction.direction,
                  stopIndex: stopIndex,
                  after: seconds,
                  mask: mask
              ) else {
            return "No trips left today"
        }
        let minutes = max(0, Int((Double(next.arrival - seconds) / 60).rounded()))
        return "Next \(TransitClock.timeString(secondsSinceMidnight: next.arrival)) · in \(minutes) min"
    }

    private func defaultStopIndex(in direction: RouteDirection?) -> Int? {
        guard let direction else { return nil }
        let candidates = direction.stopIndices.compactMap { index -> (Int, Double)? in
            guard let stop = store.stop(at: index) else { return nil }
            guard let user = model.userCoordinate else { return (index, 0) }
            let dx = stop.latitude - user.latitude
            let dy = (stop.longitude - user.longitude) * cos(user.latitude * .pi / 180)
            return (index, dx * dx + dy * dy)
        }
        return candidates.min { $0.1 < $1.1 }?.0 ?? direction.stopIndices.first
    }

    private func applySelection() {
        guard let direction = currentDirection,
              let stopIndex = selectedStopIndex else { return }
        model.applySelection(routeIndex: routeIndex, directionID: direction.id, stopIndex: stopIndex)
    }
}

