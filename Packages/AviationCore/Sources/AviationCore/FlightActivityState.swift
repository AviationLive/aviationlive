import Foundation

/// Dynamic content of the Live Activity (ActivityKit `ContentState`). Kept small (well under the 4 KB limit)
/// and free of anything invented: every optional is shown as "unavailable" by the views.
public struct FlightActivityState: Codable, Hashable, Sendable {
    public var callsign: String
    /// Full model name when AirLabs provided one, otherwise the ICAO type code.
    public var aircraftTitle: String?
    public var aircraftTitleIsModelName: Bool
    public var operatorName: String?
    public var registration: String?
    public var altitudeMeters: Double?
    public var speedKmh: Double?
    public var headingDegrees: Double?
    public var departureCode: String?
    public var arrivalCode: String?
    /// Arrival from AirLabs (estimated if available, else scheduled). Never derived from speed/distance.
    public var arrival: Date?
    public var arrivalIsEstimate: Bool
    /// Time of the aircraft position shown.
    public var positionTime: Date?
    public var signalLost: Bool
    /// Set when tracking has ended (e.g. "Landed at 14:32").
    public var endedText: String?
    public var isManual: Bool
    public var isDemo: Bool
    public var altitudeUnit: AltitudeUnit
    public var speedUnit: SpeedUnit
    /// Cache key of a locally stored photo (Phase 6). `nil` → illustration.
    public var photoKey: String?
    /// Author and licence of the photo, shown on it (required by CC BY / BY-SA). The licence is never truncated.
    public var photoAuthor: String?
    public var photoLicense: String?
    /// True when the photo shows another aircraft of the same type (optional for compatibility with older content).
    public var photoIsSimilarType: Bool?

    public var formatter: AviationFormatter { AviationFormatter(altitudeUnit: altitudeUnit, speedUnit: speedUnit) }

    public init(callsign: String, aircraftTitle: String? = nil, aircraftTitleIsModelName: Bool = false, operatorName: String? = nil,
                registration: String? = nil, altitudeMeters: Double? = nil, speedKmh: Double? = nil, headingDegrees: Double? = nil,
                departureCode: String? = nil, arrivalCode: String? = nil, arrival: Date? = nil, arrivalIsEstimate: Bool = false,
                positionTime: Date? = nil, signalLost: Bool = false, endedText: String? = nil, isManual: Bool = false,
                isDemo: Bool = false, altitudeUnit: AltitudeUnit = .feet, speedUnit: SpeedUnit = .knots, photoKey: String? = nil, photoAuthor: String? = nil, photoLicense: String? = nil, photoIsSimilarType: Bool? = nil) {
        self.callsign = callsign; self.aircraftTitle = aircraftTitle; self.aircraftTitleIsModelName = aircraftTitleIsModelName
        self.operatorName = operatorName; self.registration = registration; self.altitudeMeters = altitudeMeters
        self.speedKmh = speedKmh; self.headingDegrees = headingDegrees; self.departureCode = departureCode
        self.arrivalCode = arrivalCode; self.arrival = arrival; self.arrivalIsEstimate = arrivalIsEstimate
        self.positionTime = positionTime; self.signalLost = signalLost; self.endedText = endedText
        self.isManual = isManual; self.isDemo = isDemo; self.altitudeUnit = altitudeUnit; self.speedUnit = speedUnit
        self.photoKey = photoKey
        self.photoAuthor = photoAuthor
        self.photoLicense = photoLicense
        self.photoIsSimilarType = photoIsSimilarType
    }

    /// Builds the state from what is actually known. `detail` must already be verified to belong to this airframe.
    public static func make(target: TrackedTarget, detail: FlightDetail?, isManual: Bool, isDemo: Bool,
                            altitudeUnit: AltitudeUnit, speedUnit: SpeedUnit, photoKey: String? = nil, photo: AircraftPhoto? = nil) -> FlightActivityState {
        let a = target.aircraft
        // AirLabs' model name first, then a decode of the ICAO type code; the bare code only if neither is known.
        let model = detail?.model ?? AircraftTypeDirectory.name(icao: a.aircraftICAO ?? detail?.aircraftICAO)
        let airlineCode = a.airlineICAO ?? detail?.airlineICAO
        let airlineIATA = a.airlineIATA ?? detail?.airlineIATA
        let countdown = detail?.arrivalForCountdown
        var ended: String?
        switch target.ended {
        case .landed(let arrival)?:
            ended = arrival.map { "Landed \($0.formatted(date: .omitted, time: .shortened))" } ?? "Landed"
        case .disappeared?:
            ended = "Signal lost"
        case nil:
            ended = nil
        }
        return FlightActivityState(
            callsign: a.callsign,
            aircraftTitle: model ?? a.aircraftICAO ?? detail?.aircraftICAO,
            aircraftTitleIsModelName: model != nil,
            operatorName: AirlineDirectory.name(icao: airlineCode, iata: airlineIATA) ?? airlineCode ?? airlineIATA,
            registration: a.registration ?? detail?.registration,
            altitudeMeters: a.altitudeMeters,
            speedKmh: a.groundSpeedKmh,
            headingDegrees: a.headingDegrees,
            departureCode: a.departureCode ?? detail?.departure.code,
            arrivalCode: a.arrivalCode ?? detail?.arrival.code,
            arrival: countdown?.date,
            arrivalIsEstimate: countdown?.isEstimate ?? false,
            positionTime: a.updated ?? target.lastSeenAt,
            signalLost: target.isSignalLost,
            endedText: ended,
            isManual: isManual,
            isDemo: isDemo,
            altitudeUnit: altitudeUnit,
            speedUnit: speedUnit,
            photoKey: photoKey, photoAuthor: photoKey == nil ? nil : photo?.author,
            photoLicense: photoKey == nil ? nil : photo?.licenseName,
            photoIsSimilarType: photoKey == nil ? nil : (photo?.similarTypeName != nil))
    }
}

/// Airline names for display. Codes not listed are shown as codes — never guessed.
public enum AirlineDirectory {
    /// ICAO → (IATA, name). Curated list of common operators.
    static let byICAO: [String: (iata: String, name: String)] = [
        "FIN": ("AY", "Finnair"), "BAW": ("BA", "British Airways"), "DLH": ("LH", "Lufthansa"),
        "AFR": ("AF", "Air France"), "KLM": ("KL", "KLM"), "SAS": ("SK", "SAS"),
        "NAX": ("DY", "Norwegian"), "NSZ": ("D8", "Norwegian"), "RYR": ("FR", "Ryanair"),
        "EZY": ("U2", "easyJet"), "WZZ": ("W6", "Wizz Air"), "UAE": ("EK", "Emirates"),
        "QTR": ("QR", "Qatar Airways"), "THY": ("TK", "Turkish Airlines"), "AAL": ("AA", "American Airlines"),
        "DAL": ("DL", "Delta Air Lines"), "UAL": ("UA", "United Airlines"), "SWR": ("LX", "Swiss"),
        "AUA": ("OS", "Austrian Airlines"), "IBE": ("IB", "Iberia"), "VLG": ("VY", "Vueling"),
        "TAP": ("TP", "TAP Air Portugal"), "LOT": ("LO", "LOT Polish Airlines"), "BTI": ("BT", "airBaltic"),
        "ETD": ("EY", "Etihad Airways"), "SIA": ("SQ", "Singapore Airlines"), "CPA": ("CX", "Cathay Pacific"),
        "JAL": ("JL", "Japan Airlines"), "ANA": ("NH", "All Nippon Airways"), "ACA": ("AC", "Air Canada"),
        "EIN": ("EI", "Aer Lingus"), "ICE": ("FI", "Icelandair"), "BEL": ("SN", "Brussels Airlines"),
        "EWG": ("EW", "Eurowings"), "CFG": ("DE", "Condor"), "TRA": ("HV", "Transavia"),
        "AEE": ("A3", "Aegean Airlines"), "FDX": ("FX", "FedEx"), "UPS": ("5X", "UPS Airlines"),
        "CLX": ("CV", "Cargolux"), "QFA": ("QF", "Qantas"), "KAL": ("KE", "Korean Air"),
        "CCA": ("CA", "Air China"), "CES": ("MU", "China Eastern"), "CSN": ("CZ", "China Southern"),
        "ETH": ("ET", "Ethiopian Airlines"), "SVA": ("SV", "Saudia"), "JBU": ("B6", "JetBlue"),
        "SWA": ("WN", "Southwest Airlines"), "ASA": ("AS", "Alaska Airlines"), "AIC": ("AI", "Air India"),
        "VIR": ("VS", "Virgin Atlantic"), "ITY": ("AZ", "ITA Airways"), "PGT": ("PC", "Pegasus Airlines"),
    ]

    static let byIATA: [String: String] = {
        var m: [String: String] = [:]
        for (_, v) in byICAO where m[v.iata] == nil { m[v.iata] = v.name }
        return m
    }()

    public static func name(icao: String?, iata: String?) -> String? {
        if let icao, let n = byICAO[icao.uppercased()]?.name { return n }
        if let iata, let n = byIATA[iata.uppercased()] { return n }
        return nil
    }
}

extension FlightActivityState {
    /// When the Live Activity should be shown as stale: `staleAfter` past the last position, but no later than the
    /// arrival time. Ended flights never go stale.
    public func staleDate(staleAfter: TimeInterval, now: Date = .now) -> Date? {
        guard endedText == nil else { return nil }
        var date = (positionTime ?? now).addingTimeInterval(staleAfter)
        if let arrival, arrival > now { date = min(date, arrival) }
        return date
    }
}
