import Foundation

public struct AircraftFilterCriteria: Equatable, Sendable {
    public var minAltitudeMeters: Double
    public var maxAltitudeMeters: Double
    public var radiusMeters: Double

    public init(minAltitudeMeters: Double, maxAltitudeMeters: Double, radiusMeters: Double) {
        self.minAltitudeMeters = minAltitudeMeters
        self.maxAltitudeMeters = maxAltitudeMeters
        self.radiusMeters = radiusMeters
    }
}

public enum IneligibilityReason: String, Sendable, Hashable {
    case unknownAltitude, belowMinimumAltitude, aboveMaximumAltitude, outsideRadius

    public var title: String {
        switch self {
        case .unknownAltitude: "Altitude unknown"
        case .belowMinimumAltitude: "Below minimum altitude"
        case .aboveMaximumAltitude: "Above maximum altitude"
        case .outsideRadius: "Outside search radius"
        }
    }
}

/// An aircraft with its computed relationship to the observer.
public struct RankedAircraft: Identifiable, Hashable, Sendable {
    public var aircraft: Aircraft
    /// Great-circle ground distance from the observer, metres.
    public var distanceMeters: Double
    /// Bearing from the observer to the aircraft, degrees true.
    public var bearingDegrees: Double
    public var ineligibility: IneligibilityReason?

    public var id: String { aircraft.id }
    public var isEligible: Bool { ineligibility == nil }
}

public enum AircraftRanking {
    /// Computes distance and eligibility for each aircraft and sorts by ground distance (nearest first).
    /// Aircraft whose altitude is unknown are never eligible: the filter cannot be verified for them.
    public static func rank(_ aircraft: [Aircraft], from origin: Coordinate,
                            criteria: AircraftFilterCriteria) -> [RankedAircraft] {
        aircraft.compactMap { a -> RankedAircraft? in
            guard a.coordinate.isValid else { return nil }
            let d = Geo.distanceMeters(origin, a.coordinate)
            let reason: IneligibilityReason?
            if d > criteria.radiusMeters { reason = .outsideRadius }
            else if let alt = a.altitudeMeters {
                if alt < criteria.minAltitudeMeters { reason = .belowMinimumAltitude }
                else if alt > criteria.maxAltitudeMeters { reason = .aboveMaximumAltitude }
                else { reason = nil }
            } else { reason = .unknownAltitude }
            return RankedAircraft(aircraft: a, distanceMeters: d,
                                  bearingDegrees: Geo.bearingDegrees(from: origin, to: a.coordinate),
                                  ineligibility: reason)
        }
        .sorted { lhs, rhs in
            lhs.distanceMeters != rhs.distanceMeters ? lhs.distanceMeters < rhs.distanceMeters : lhs.id < rhs.id
        }
    }
}

public enum DataFreshness: Equatable, Sendable {
    case current, stale, unknown

    /// Positions older than `staleAfter` seconds are considered stale.
    public static func of(_ updated: Date?, now: Date = .now, staleAfter: TimeInterval = 180) -> DataFreshness {
        guard let updated else { return .unknown }
        return now.timeIntervalSince(updated) > staleAfter ? .stale : .current
    }
}
