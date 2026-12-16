import SwiftUI
import UIKit

struct MapScreen: View {
    @State private var model: AppModel
    @State private var showDebugOffers = ProcessInfo.processInfo.environment["DEMO_OFFERS"] == "1"
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    init(model: AppModel? = nil) {
        _model = State(initialValue: model ?? AppModel())
    }

    var body: some View {
        TransitMapView(model: model)
            .ignoresSafeArea()
            .accessibilityLabel("Map of Naples")
            .accessibilityIdentifier("map")
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 10) {
                    header
                    freshnessBanner
                    locationBanner
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomCard
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .sheet(isPresented: $model.isShowingSearch) {
                DestinationSearchView(model: model)
            }
            .sheet(isPresented: $model.isShowingDirections) {
                DirectionsView(model: model)
            }
            .sheet(isPresented: $model.isShowingPlanner) {
                TripPlannerView(model: model)
            }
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
            .onOpenURL { url in
                model.handleDeepLink(url)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    model.refreshRecentSearches()
                }
            }
            .sheet(isPresented: $showDebugOffers) {
                if let index = model.debugDestinationIndex {
                    NavigationStack {
                        OffersView(model: model, destinationStopIndex: index)
                    }
                }
            }
    }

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

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                model.openSearch()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                    Text(model.activePlaceName ?? "Where to?")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if model.pinnedPlace != nil {
                        Image(systemName: "mappin.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search destination")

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
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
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

    // MARK: - Bottom card

    @ViewBuilder
    private var bottomCard: some View {
        if model.destinationPlace != nil {
            destinationCard
        } else if model.searchedPlace != nil {
            placeCard
        } else if model.selectedRoute == nil {
            emptyCard
        } else {
            trackedCard
        }
    }

    // MARK: - Searched place (pop-up with Directions)

    private var placeCard: some View {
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
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.isSaved(place) ? "Remove saved place" : "Save place")
                }

                Button {
                    model.clearDestination()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear destination")
            }

            Button {
                model.startDirections()
            } label: {
                Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Destination / directions summary

    private var destinationCard: some View {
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
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.isSaved(place) ? "Remove saved place" : "Save place")
                }

                Button {
                    model.clearDestination()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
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
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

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
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .tint(model.isRiding ? .red : .accentColor)
                }
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .frame(maxWidth: .infinity, alignment: .leading)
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

    // MARK: - Empty state

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where do you want to go?")
                .font(.title3.weight(.bold))
            Text("Search any place in Naples, then compare car, walk, bike and public transport. Live ANM buses show up when a bus is part of your trip.")
                .font(.caption)
                .foregroundStyle(.secondary)

            SavedPlaceChips(model: model)

            Button {
                model.openSearch()
            } label: {
                Label("Search destination", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button("Browse bus lines") {
                model.openPicker()
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Tracked line

    private var trackedCard: some View {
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

                Button("Change") { model.openPlanner() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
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
                } else {
                    Button(model.isWaiting ? "Stop waiting" : "I'm waiting") {
                        model.toggleWaiting()
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)

                    Button("Board") {
                        model.toggleRiding()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(model.vehicles.isEmpty)
                }
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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

// MARK: - Previews

#Preview("Live map") {
    MapScreen(model: AppModel(preview: true))
}

#Preview("Directions") {
    DirectionsView(model: AppModel(preview: true))
}
