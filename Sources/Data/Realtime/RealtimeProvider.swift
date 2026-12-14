import Foundation

/// Abstraction for live vehicle positions. ANM and EAV do not publish a
/// public GTFS-RT feed yet (as of Dec 2026), so the default provider returns
/// nothing and the UI falls back to the demo vehicle.
///
/// TODO: wire a GTFS-RT (protobuf) provider once a feed is confirmed, and
/// keep `Vehicle.id` in sync with GTFS `vehicle_id` so annotations can be
/// updated instead of recreated.
protocol RealtimeVehicleProviding {
    func vehicles(onRoute routeID: String) async throws -> [Vehicle]
}

struct EmptyRealtimeProvider: RealtimeVehicleProviding {
    func vehicles(onRoute routeID: String) async throws -> [Vehicle] {
        []
    }
}
