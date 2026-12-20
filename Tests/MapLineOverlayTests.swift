import Testing
import Foundation
import CoreLocation
@testable import HowToGo

@Suite("On-demand transit line overlays")
@MainActor
struct MapLineOverlayTests {
    private static let fixtureStore: TransitStore = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/small_transit.json")
        return try! TransitStore(contentsOf: url)
    }()

    private func fixtureRouteAndDirection(
        withShape: Bool = true
    ) throws -> (routeIndex: Int, direction: RouteDirection) {
        let store = Self.fixtureStore
        for routeIndex in store.routes.indices {
            if let direction = store.directions(for: routeIndex).first(where: {
                !withShape || $0.shape.count >= 2
            }) {
                return (routeIndex, direction)
            }
        }
        throw NSError(domain: "MapLineOverlayTests", code: 1)
    }

    @Test("Idle launch has zero transit line overlays")
    func idleHasNoOverlays() {
        let store = Self.fixtureStore
        let overlay = MapLineOverlayPlanner.overlay(
            selectedRouteIndex: nil,
            selectedDirection: nil,
            store: store,
            directionsOverlay: nil
        )
        #expect(overlay == nil, "an idle map must not draw a base rail layer or any transit line")
    }

    @Test("Choosing a line adds exactly one full-line overlay in the line colour")
    func chosenLineDrawsExactOverlay() throws {
        let store = Self.fixtureStore
        let picked = try fixtureRouteAndDirection()
        let route = try #require(store.route(at: picked.routeIndex))
        let overlay = try #require(MapLineOverlayPlanner.overlay(
            selectedRouteIndex: picked.routeIndex,
            selectedDirection: picked.direction,
            store: store,
            directionsOverlay: nil
        ))

        #expect(overlay.segments.count == 1)
        let segment = try #require(overlay.segments.first)
        #expect(segment.style == .transit(
            color: RouteColor.forRoute(route),
            role: .fullLine
        ))
        #expect(segment.coordinates.count == picked.direction.shape.count)
        #expect(segment.coordinates.first?.latitude == picked.direction.shape.first?.latitude)
        #expect(segment.coordinates.last?.longitude == picked.direction.shape.last?.longitude)
        #expect(overlay.id == "line-\(picked.routeIndex)-\(picked.direction.id)")
    }

    @Test("A journey overlay keeps its light full line and strong focused leg without a duplicate")
    func journeyOverlayIsExact() throws {
        let model = AppModel(preview: true)
        let directionsOverlay = try #require(model.directionsOverlay)
        let displayed = try #require(MapLineOverlayPlanner.overlay(
            selectedRouteIndex: model.selectedRouteIndex,
            selectedDirection: model.selectedDirection,
            store: model.store,
            directionsOverlay: directionsOverlay
        ))

        #expect(displayed.id == directionsOverlay.id)
        #expect(displayed.segments.count == directionsOverlay.segments.count)
        let roles = displayed.segments.compactMap { segment -> TransitOverlayRole? in
            if case let .transit(_, role) = segment.style { return role }
            return nil
        }
        #expect(roles.contains(.fullLine), "the whole chosen line is drawn as a light tint")
        #expect(
            roles.filter { $0 == .userLeg }.count == 1,
            "exactly the focused rider leg is drawn in the strong colour"
        )
        #expect(
            !displayed.segments.contains { $0.id.hasPrefix("line-") },
            "the journey overlay must not add a second plain line polyline"
        )
    }

    @Test("Clearing the selection removes the chosen line overlay")
    func clearingRemovesOverlays() throws {
        let model = AppModel(preview: true)
        model.clearSelection()
        let store = model.store
        let routeIndex = try #require(store.routes.indices.first { index in
            store.directions(for: index).contains { $0.shape.count >= 2 }
        })
        let direction = try #require(store.directions(for: routeIndex).first { $0.shape.count >= 2 })
        let stop = try #require(direction.stopIndices.first)

        model.applySelection(
            routeIndex: routeIndex,
            directionID: direction.id,
            stopIndex: stop
        )
        #expect(model.directionsOverlay == nil)
        let chosen = try #require(MapLineOverlayPlanner.overlay(
            selectedRouteIndex: model.selectedRouteIndex,
            selectedDirection: model.selectedDirection,
            store: model.store,
            directionsOverlay: model.directionsOverlay
        ))
        #expect(chosen.segments.count == 1)

        model.clearSelection()
        #expect(model.selectedDirection == nil)
        #expect(model.directionsOverlay == nil)
        let afterClear = MapLineOverlayPlanner.overlay(
            selectedRouteIndex: model.selectedRouteIndex,
            selectedDirection: model.selectedDirection,
            store: model.store,
            directionsOverlay: model.directionsOverlay
        )
        #expect(afterClear == nil, "clearing the selection must remove every overlay")
    }

    @Test("Repeated refresh ticks keep the overlay id and only rebuild on a real change")
    func noOneSecondRebuild() throws {
        let model = AppModel(preview: true)
        let initialID = try #require(model.directionsOverlay?.id)
        for _ in 0..<4 {
            model.refresh()
        }
        #expect(model.directionsOverlay?.id == initialID, "a 1-second tick must not rebuild the overlay")

        let store = Self.fixtureStore
        let picked = try fixtureRouteAndDirection()
        let first = MapLineOverlayPlanner.overlay(
            selectedRouteIndex: picked.routeIndex,
            selectedDirection: picked.direction,
            store: store,
            directionsOverlay: nil
        )
        let second = MapLineOverlayPlanner.overlay(
            selectedRouteIndex: picked.routeIndex,
            selectedDirection: picked.direction,
            store: store,
            directionsOverlay: nil
        )
        #expect(first?.id == second?.id)
        #expect(first?.segments.count == second?.segments.count)
    }

    @Test("Map source builds lines on demand and has no base rail layer left")
    func mapSourceOnDemandGuard() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/Map/TransitMapView.swift"),
            encoding: .utf8
        )
        #expect(source.contains("MapLineOverlayPlanner.overlay"))
        #expect(source.contains("guard overlay.id != drawnOverlayID else { return }"))
        #expect(source.contains("overlays=%d"), "debug status must expose the overlay count")
        #expect(!source.contains("BaseRailLineBuilder"))
        #expect(!source.contains("baseRailLines"))
        #expect(!source.contains("baseRailColors"))
        #expect(!source.contains("didBuildBaseRailLines"))
        #expect(!source.contains("syncBaseRailVisibility"))
        #expect(!source.contains("updateRoute("))

        let planner = try String(
            contentsOf: root.appendingPathComponent("Sources/Map/MapLineOverlay.swift"),
            encoding: .utf8
        )
        #expect(planner.contains("drawn strictly on demand"))
    }
}
