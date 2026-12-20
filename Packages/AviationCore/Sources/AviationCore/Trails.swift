import Foundation

/// Builds flight trails from positions observed across refreshes (AirLabs `/flights` has no history).
public struct TrailAccumulator: Sendable {
    public struct Point: Hashable, Sendable { public var coordinate: Coordinate; public var at: Date }

    public private(set) var trails: [String: [Point]] = [:]
    public var maxPoints = 60
    public var maxAge: TimeInterval = 45 * 60
    /// Ignore jitter smaller than this, metres.
    public var minSpacing: Double = 150

    public init() {}

    public mutating func ingest(_ aircraft: [Aircraft], at now: Date) {
        for a in aircraft {
            let when = a.updated ?? now
            var pts = trails[a.id] ?? []
            if let last = pts.last {
                if when <= last.at { continue }
                if Geo.distanceMeters(last.coordinate, a.coordinate) < minSpacing { continue }
            }
            pts.append(Point(coordinate: a.coordinate, at: when))
            if pts.count > maxPoints { pts.removeFirst(pts.count - maxPoints) }
            trails[a.id] = pts
        }
        trails = trails.compactMapValues { pts in
            let kept = pts.filter { now.timeIntervalSince($0.at) <= maxAge }
            return kept.isEmpty ? nil : kept
        }
    }

    /// Seeds a trail directly (used for demo data).
    public mutating func seed(_ id: String, _ coordinates: [Coordinate], endingAt end: Date, interval: TimeInterval) {
        let n = coordinates.count
        trails[id] = coordinates.enumerated().map { i, c in Point(coordinate: c, at: end.addingTimeInterval(-Double(n - 1 - i) * interval)) }
    }

    public func coordinates(for id: String) -> [Coordinate] { trails[id]?.map(\.coordinate) ?? [] }
}
