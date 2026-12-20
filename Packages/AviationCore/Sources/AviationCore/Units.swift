import Foundation

// Internal canonical units match AirLabs v9:
//   altitude: metres, speed: km/h, distance: metres.
// Every conversion to display units goes through `UnitConversion`, so nothing is implicit.

public enum AltitudeUnit: String, CaseIterable, Codable, Sendable, Identifiable {
    case feet, meters
    public var id: String { rawValue }
    public var symbol: String { self == .feet ? "ft" : "m" }
    public var title: String { self == .feet ? "Feet" : "Metres" }
}

public enum SpeedUnit: String, CaseIterable, Codable, Sendable, Identifiable {
    case knots, kilometersPerHour, milesPerHour
    public var id: String { rawValue }
    public var symbol: String {
        switch self { case .knots: "kt"; case .kilometersPerHour: "km/h"; case .milesPerHour: "mph" }
    }
    public var title: String {
        switch self { case .knots: "Knots"; case .kilometersPerHour: "Kilometres per hour"; case .milesPerHour: "Miles per hour" }
    }
}

public enum DistanceUnit: String, CaseIterable, Codable, Sendable, Identifiable {
    case nauticalMiles, kilometers, statuteMiles
    public var id: String { rawValue }
    public var symbol: String {
        switch self { case .nauticalMiles: "NM"; case .kilometers: "km"; case .statuteMiles: "mi" }
    }
    public var title: String {
        switch self { case .nauticalMiles: "Nautical miles"; case .kilometers: "Kilometres"; case .statuteMiles: "Statute miles" }
    }
}

public enum UnitConversion {
    public static let metersPerFoot = 0.3048
    public static let metersPerNauticalMile = 1852.0
    public static let metersPerStatuteMile = 1609.344
    public static let kmhPerKnot = 1.852
    public static let kmhPerMph = 1.609344

    public static func altitude(meters: Double, to unit: AltitudeUnit) -> Double {
        unit == .feet ? meters / metersPerFoot : meters
    }
    public static func altitudeMeters(_ value: Double, from unit: AltitudeUnit) -> Double {
        unit == .feet ? value * metersPerFoot : value
    }

    public static func speed(kmh: Double, to unit: SpeedUnit) -> Double {
        switch unit {
        case .knots: kmh / kmhPerKnot
        case .kilometersPerHour: kmh
        case .milesPerHour: kmh / kmhPerMph
        }
    }
    public static func speedKmh(_ value: Double, from unit: SpeedUnit) -> Double {
        switch unit {
        case .knots: value * kmhPerKnot
        case .kilometersPerHour: value
        case .milesPerHour: value * kmhPerMph
        }
    }

    public static func distance(meters: Double, to unit: DistanceUnit) -> Double {
        switch unit {
        case .nauticalMiles: meters / metersPerNauticalMile
        case .kilometers: meters / 1000
        case .statuteMiles: meters / metersPerStatuteMile
        }
    }
    public static func distanceMeters(_ value: Double, from unit: DistanceUnit) -> Double {
        switch unit {
        case .nauticalMiles: value * metersPerNauticalMile
        case .kilometers: value * 1000
        case .statuteMiles: value * metersPerStatuteMile
        }
    }
}

/// Formats aviation values for display. Missing input yields `nil`; callers decide how to show "unavailable".
public struct AviationFormatter: Sendable {
    public var altitudeUnit: AltitudeUnit
    public var speedUnit: SpeedUnit
    public var distanceUnit: DistanceUnit
    public var locale: Locale

    public init(altitudeUnit: AltitudeUnit = .feet, speedUnit: SpeedUnit = .knots,
                distanceUnit: DistanceUnit = .nauticalMiles, locale: Locale = .current) {
        self.altitudeUnit = altitudeUnit; self.speedUnit = speedUnit
        self.distanceUnit = distanceUnit; self.locale = locale
    }

    private func number(_ v: Double, fractionDigits: Int) -> String {
        v.formatted(.number.precision(.fractionLength(fractionDigits)).grouping(.automatic).locale(locale))
    }

    public func altitude(meters: Double?) -> String? {
        guard let meters, meters.isFinite else { return nil }
        // AirLabs reports whole metres; converting to feet would show false precision (e.g. 37,001 ft).
        // Feet are shown in 25 ft steps (the resolution of transponder altitude reports).
        let value = UnitConversion.altitude(meters: meters, to: altitudeUnit)
        let shown = altitudeUnit == .feet ? (value / 25).rounded() * 25 : value.rounded()
        return "\(number(shown, fractionDigits: 0)) \(altitudeUnit.symbol)"
    }

    public func speed(kmh: Double?) -> String? {
        guard let kmh, kmh.isFinite else { return nil }
        return "\(number(UnitConversion.speed(kmh: kmh, to: speedUnit).rounded(), fractionDigits: 0)) \(speedUnit.symbol)"
    }

    public func distance(meters: Double?) -> String? {
        guard let meters, meters.isFinite else { return nil }
        let v = UnitConversion.distance(meters: meters, to: distanceUnit)
        return "\(number(v, fractionDigits: v < 100 ? 1 : 0)) \(distanceUnit.symbol)"
    }

    /// Vertical speed, shown per minute in the altitude unit (ft/min or m/min). Input is km/h as returned by AirLabs.
    public func verticalSpeed(kmh: Double?) -> String? {
        guard let kmh, kmh.isFinite else { return nil }
        let metersPerMinute = kmh * 1000 / 60
        let v = UnitConversion.altitude(meters: metersPerMinute, to: altitudeUnit).rounded()
        let sign = v > 0 ? "+" : ""
        return "\(sign)\(number(v, fractionDigits: 0)) \(altitudeUnit.symbol)/min"
    }

    public func heading(_ degrees: Double?) -> String? {
        guard let degrees, degrees.isFinite else { return nil }
        let d = Int(Geo.normalizedBearing(degrees).rounded()) % 360
        return String(format: "%03d°", d)
    }
}
