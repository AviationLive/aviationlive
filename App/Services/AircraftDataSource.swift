import Foundation
import AviationCore

enum DataSourceKind: Sendable {
    case demo, airLabs
}

/// Anything that can return aircraft inside bounding boxes. For AirLabs, one box = one counted API call.
protocol AircraftDataSource: Sendable {
    var kind: DataSourceKind { get }
    func fetchAircraft(in boxes: [BoundingBox], kind: RequestKind, policy: QuotaPolicy) async throws -> [Aircraft]
    func search(_ query: FlightQuery, policy: QuotaPolicy) async throws -> [Aircraft]
    func flightDetail(_ id: FlightIdentifier, kind: RequestKind, policy: QuotaPolicy) async throws -> FlightDetail?
}

struct AirLabsAircraftDataSource: AircraftDataSource {
    let kind: DataSourceKind = .airLabs
    let client: AirLabsClient

    func fetchAircraft(in boxes: [BoundingBox], kind: RequestKind, policy: QuotaPolicy) async throws -> [Aircraft] {
        try await client.flights(in: boxes, kind: kind, policy: policy)
    }

    func search(_ query: FlightQuery, policy: QuotaPolicy) async throws -> [Aircraft] {
        try await client.flights(matching: query, kind: .manual, policy: policy)
    }

    func flightDetail(_ id: FlightIdentifier, kind: RequestKind, policy: QuotaPolicy) async throws -> FlightDetail? {
        try await client.flight(id, kind: kind, policy: policy)
    }
}

/// Demo traffic anchored to the user's location (or the requested area if no location is known). Costs nothing.
actor DemoAircraftDataSource: AircraftDataSource {
    nonisolated let kind: DataSourceKind = .demo
    private var anchor: Coordinate?

    func setAnchor(_ coordinate: Coordinate) {
        if let anchor, Geo.distanceMeters(anchor, coordinate) < 50_000 { return }
        anchor = coordinate
    }

    func fetchAircraft(in boxes: [BoundingBox], kind: RequestKind, policy: QuotaPolicy) async throws -> [Aircraft] {
        try await Task.sleep(for: .milliseconds(350))
        guard let first = boxes.first else { return [] }
        let all = MockAircraftFactory.aircraft(around: anchor ?? first.center)
        return all.filter { a in boxes.contains { $0.contains(a.coordinate) } }
    }

    func trails(near center: Coordinate) -> [String: [Coordinate]] {
        MockAircraftFactory.trails(around: anchor ?? center)
    }

    func search(_ query: FlightQuery, policy: QuotaPolicy) async throws -> [Aircraft] { [] }

    func flightDetail(_ id: FlightIdentifier, kind: RequestKind, policy: QuotaPolicy) async throws -> FlightDetail? {
        try await Task.sleep(for: .milliseconds(250))
        return MockAircraftFactory.detail(for: id, around: anchor ?? Coordinate(latitude: 0, longitude: 0))
    }
}
