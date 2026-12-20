import Foundation
import AviationCore

enum DataSourceKind: Sendable {
    case demo, airLabs
}

/// Anything that can return aircraft inside bounding boxes.
/// The AirLabs implementation (Phase 2) will sit behind the quota manager; one box = one API call.
protocol AircraftDataSource: Sendable {
    var kind: DataSourceKind { get }
    func fetchAircraft(in boxes: [BoundingBox]) async throws -> [Aircraft]
    func trails(in boxes: [BoundingBox]) async -> [String: [Coordinate]]
}

/// Demo traffic anchored to the user's location (or the requested area if no location is known).
actor DemoAircraftDataSource: AircraftDataSource {
    nonisolated let kind: DataSourceKind = .demo
    private var anchor: Coordinate?

    func setAnchor(_ coordinate: Coordinate) {
        // Re-anchor only after a significant move so demo traffic does not jump around.
        if let anchor, Geo.distanceMeters(anchor, coordinate) < 50_000 { return }
        anchor = coordinate
    }

    func fetchAircraft(in boxes: [BoundingBox]) async throws -> [Aircraft] {
        try await Task.sleep(for: .milliseconds(350))   // behave like a network call
        guard let first = boxes.first else { return [] }
        let all = MockAircraftFactory.aircraft(around: anchor ?? first.center)
        return all.filter { a in boxes.contains { $0.contains(a.coordinate) } }
    }

    func trails(in boxes: [BoundingBox]) async -> [String: [Coordinate]] {
        guard let first = boxes.first else { return [:] }
        return MockAircraftFactory.trails(around: anchor ?? first.center)
    }
}
