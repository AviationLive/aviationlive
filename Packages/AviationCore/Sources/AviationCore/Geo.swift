import Foundation

/// A WGS-84 coordinate. Kept independent of CoreLocation so the core is testable on any platform.
public struct Coordinate: Hashable, Codable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

public enum Geo {
    /// Mean Earth radius (IUGG), metres.
    public static let earthRadiusMeters = 6_371_008.8

    @inline(__always) static func rad(_ d: Double) -> Double { d * .pi / 180 }
    @inline(__always) static func deg(_ r: Double) -> Double { r * 180 / .pi }

    /// Great-circle distance using the Haversine formula, in metres.
    public static func distanceMeters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let dLat = rad(b.latitude - a.latitude)
        let dLng = rad(b.longitude - a.longitude)
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(rad(a.latitude)) * cos(rad(b.latitude)) * sin(dLng / 2) * sin(dLng / 2)
        return 2 * earthRadiusMeters * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from `a` to `b`, degrees true, 0..<360.
    public static func bearingDegrees(from a: Coordinate, to b: Coordinate) -> Double {
        let φ1 = rad(a.latitude), φ2 = rad(b.latitude), Δλ = rad(b.longitude - a.longitude)
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return normalizedBearing(deg(atan2(y, x)))
    }

    /// Point reached travelling `distanceMeters` from `origin` on initial bearing `bearingDegrees`.
    public static func destination(from origin: Coordinate, bearingDegrees: Double, distanceMeters: Double) -> Coordinate {
        let δ = distanceMeters / earthRadiusMeters
        let θ = rad(bearingDegrees)
        let φ1 = rad(origin.latitude), λ1 = rad(origin.longitude)
        let φ2 = asin(sin(φ1) * cos(δ) + cos(φ1) * sin(δ) * cos(θ))
        let λ2 = λ1 + atan2(sin(θ) * sin(δ) * cos(φ1), cos(δ) - sin(φ1) * sin(φ2))
        return Coordinate(latitude: deg(φ2), longitude: normalizedLongitude(deg(λ2)))
    }

    public static func normalizedLongitude(_ lng: Double) -> Double {
        var x = (lng + 180).truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        return x - 180
    }

    public static func normalizedBearing(_ b: Double) -> Double {
        let x = b.truncatingRemainder(dividingBy: 360)
        return x < 0 ? x + 360 : x
    }
}

/// A geographic box in the order AirLabs expects: south-west lat, south-west lng, north-east lat, north-east lng.
/// A single box never crosses the antimeridian (`west <= east`); callers receive two boxes instead.
public struct BoundingBox: Hashable, Codable, Sendable {
    public var south: Double
    public var west: Double
    public var north: Double
    public var east: Double

    public init(south: Double, west: Double, north: Double, east: Double) {
        self.south = south; self.west = west; self.north = north; self.east = east
    }

    /// Value for the AirLabs `bbox` parameter.
    public var apiValue: String {
        [south, west, north, east].map { String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), $0) }
            .joined(separator: ",")
    }

    public var center: Coordinate {
        Coordinate(latitude: (south + north) / 2, longitude: (west + east) / 2)
    }

    public func contains(_ c: Coordinate) -> Bool {
        c.latitude >= south && c.latitude <= north && c.longitude >= west && c.longitude <= east
    }

    /// Boxes covering a circle of `radiusMeters` around `center`.
    /// Returns two boxes when the circle crosses the antimeridian and a full-longitude box near the poles.
    public static func boxes(around center: Coordinate, radiusMeters: Double) -> [BoundingBox] {
        let angular = radiusMeters / Geo.earthRadiusMeters          // radians
        let dLat = Geo.deg(angular)
        let south = center.latitude - dLat
        let north = center.latitude + dLat
        if north >= 90 || south <= -90 {
            return [BoundingBox(south: max(-90, south), west: -180, north: min(90, north), east: 180)]
        }
        // Exact longitudinal half-width of a spherical cap at this latitude.
        let ratio = sin(angular) / cos(Geo.rad(center.latitude))
        guard ratio < 1 else {
            return [BoundingBox(south: south, west: -180, north: north, east: 180)]
        }
        let dLng = Geo.deg(asin(ratio))
        return split(south: south, north: north, west: center.longitude - dLng, east: center.longitude + dLng)
    }

    /// Boxes covering a map region given by its centre and spans (degrees).
    public static func boxes(center: Coordinate, latitudeDelta: Double, longitudeDelta: Double) -> [BoundingBox] {
        let south = max(-90, center.latitude - latitudeDelta / 2)
        let north = min(90, center.latitude + latitudeDelta / 2)
        if longitudeDelta >= 360 { return [BoundingBox(south: south, west: -180, north: north, east: 180)] }
        return split(south: south, north: north,
                     west: center.longitude - longitudeDelta / 2, east: center.longitude + longitudeDelta / 2)
    }

    static func split(south: Double, north: Double, west: Double, east: Double) -> [BoundingBox] {
        if west < -180 {
            return [BoundingBox(south: south, west: west + 360, north: north, east: 180),
                    BoundingBox(south: south, west: -180, north: north, east: east)]
        }
        if east > 180 {
            return [BoundingBox(south: south, west: west, north: north, east: 180),
                    BoundingBox(south: south, west: -180, north: north, east: east - 360)]
        }
        return [BoundingBox(south: south, west: west, north: north, east: east)]
    }
}
