import Foundation

/// A live aircraft position as reported by a data source. Every descriptive field is optional:
/// a missing value means "not provided", never a guess.
/// Units: altitude metres, speeds km/h (AirLabs v9 native units).
public struct Aircraft: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var hex: String?
    public var registration: String?
    public var flightIATA: String?
    public var flightICAO: String?
    public var flightNumber: String?
    public var airlineIATA: String?
    public var airlineICAO: String?
    public var aircraftICAO: String?
    public var departureIATA: String?
    public var departureICAO: String?
    public var arrivalIATA: String?
    public var arrivalICAO: String?
    public var coordinate: Coordinate
    public var altitudeMeters: Double?
    public var headingDegrees: Double?
    public var groundSpeedKmh: Double?
    public var verticalSpeedKmh: Double?
    public var squawk: String?
    public var status: String?
    /// Time of the last aircraft signal (AirLabs `updated`).
    public var updated: Date?

    public init(id: String? = nil, hex: String? = nil, registration: String? = nil,
                flightIATA: String? = nil, flightICAO: String? = nil, flightNumber: String? = nil,
                airlineIATA: String? = nil, airlineICAO: String? = nil, aircraftICAO: String? = nil,
                departureIATA: String? = nil, departureICAO: String? = nil,
                arrivalIATA: String? = nil, arrivalICAO: String? = nil,
                coordinate: Coordinate, altitudeMeters: Double? = nil, headingDegrees: Double? = nil,
                groundSpeedKmh: Double? = nil, verticalSpeedKmh: Double? = nil, squawk: String? = nil,
                status: String? = nil, updated: Date? = nil) {
        self.hex = hex?.nilIfBlank
        self.registration = registration?.nilIfBlank
        self.flightIATA = flightIATA?.nilIfBlank
        self.flightICAO = flightICAO?.nilIfBlank
        self.flightNumber = flightNumber?.nilIfBlank
        self.airlineIATA = airlineIATA?.nilIfBlank
        self.airlineICAO = airlineICAO?.nilIfBlank
        self.aircraftICAO = aircraftICAO?.nilIfBlank
        self.departureIATA = departureIATA?.nilIfBlank
        self.departureICAO = departureICAO?.nilIfBlank
        self.arrivalIATA = arrivalIATA?.nilIfBlank
        self.arrivalICAO = arrivalICAO?.nilIfBlank
        self.coordinate = coordinate
        self.altitudeMeters = altitudeMeters
        self.headingDegrees = headingDegrees
        self.groundSpeedKmh = groundSpeedKmh
        self.verticalSpeedKmh = verticalSpeedKmh
        self.squawk = squawk?.nilIfBlank
        self.status = status?.nilIfBlank
        self.updated = updated
        self.id = id ?? Aircraft.stableID(hex: self.hex, registration: self.registration,
                                          flightICAO: self.flightICAO, flightIATA: self.flightIATA,
                                          coordinate: coordinate)
    }

    /// Identity prefers the ICAO 24-bit address, which is unique per airframe.
    public static func stableID(hex: String?, registration: String?, flightICAO: String?,
                                flightIATA: String?, coordinate: Coordinate) -> String {
        if let hex { return "hex:\(hex.lowercased())" }
        if let registration { return "reg:\(registration.uppercased())" }
        if let flightICAO { return "icao:\(flightICAO.uppercased())" }
        if let flightIATA { return "iata:\(flightIATA.uppercased())" }
        return String(format: "pos:%.3f,%.3f", coordinate.latitude, coordinate.longitude)
    }

    /// The best available identifier to show as a title. Never invented.
    public var callsign: String {
        flightIATA ?? flightICAO ?? registration ?? hex?.uppercased() ?? "Unidentified"
    }

    public var airlineCode: String? { airlineIATA ?? airlineICAO }
    public var departureCode: String? { departureIATA ?? departureICAO }
    public var arrivalCode: String? { arrivalIATA ?? arrivalICAO }

    public var flightStatus: FlightStatus { FlightStatus(raw: status) }
}

public enum FlightStatus: Equatable, Sendable {
    case scheduled, enRoute, landed, unknown(String?)

    public init(raw: String?) {
        switch raw?.lowercased() {
        case "scheduled": self = .scheduled
        case "en-route", "enroute", "en_route": self = .enRoute
        case "landed": self = .landed
        default: self = .unknown(raw)
        }
    }

    public var title: String {
        switch self {
        case .scheduled: "Scheduled"
        case .enRoute: "En route"
        case .landed: "Landed"
        case .unknown(let raw): raw.map { $0.capitalized } ?? "Unknown"
        }
    }
}

extension String {
    var nilIfBlank: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
