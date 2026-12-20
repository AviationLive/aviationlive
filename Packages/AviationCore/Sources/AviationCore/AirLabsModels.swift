import Foundation

// MARK: - Wire format (AirLabs v9)
//
// Units as documented: alt = metres, speed / v_speed = km/h, updated = UNIX seconds.
// Every field is optional and decoded tolerantly (numbers may arrive as strings, and vice versa).

struct FlightDTO: Decodable, Sendable {
    var hex, reg_number, flag, aircraft_icao: String?
    var lat, lng, alt, dir, speed, v_speed: Double?
    var squawk: String?
    var flight_number, flight_icao, flight_iata: String?
    var dep_icao, dep_iata, arr_icao, arr_iata: String?
    var airline_icao, airline_iata: String?
    var updated: Double?
    var status: String?

    enum CodingKeys: String, CodingKey {
        case hex, reg_number, flag, aircraft_icao, lat, lng, alt, dir, speed, v_speed, squawk
        case flight_number, flight_icao, flight_iata, dep_icao, dep_iata, arr_icao, arr_iata
        case airline_icao, airline_iata, updated, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hex = c.flexString(.hex); reg_number = c.flexString(.reg_number); flag = c.flexString(.flag)
        aircraft_icao = c.flexString(.aircraft_icao)
        lat = c.flexDouble(.lat); lng = c.flexDouble(.lng); alt = c.flexDouble(.alt); dir = c.flexDouble(.dir)
        speed = c.flexDouble(.speed); v_speed = c.flexDouble(.v_speed); squawk = c.flexString(.squawk)
        flight_number = c.flexString(.flight_number); flight_icao = c.flexString(.flight_icao)
        flight_iata = c.flexString(.flight_iata)
        dep_icao = c.flexString(.dep_icao); dep_iata = c.flexString(.dep_iata)
        arr_icao = c.flexString(.arr_icao); arr_iata = c.flexString(.arr_iata)
        airline_icao = c.flexString(.airline_icao); airline_iata = c.flexString(.airline_iata)
        updated = c.flexDouble(.updated); status = c.flexString(.status)
    }

    /// `nil` when the position is missing or invalid: an aircraft without a position cannot be placed or ranked.
    func toAircraft() -> Aircraft? {
        guard let lat, let lng else { return nil }
        let coordinate = Coordinate(latitude: lat, longitude: lng)
        guard coordinate.isValid else { return nil }
        return Aircraft(hex: hex, registration: reg_number, flightIATA: flight_iata, flightICAO: flight_icao,
                        flightNumber: flight_number, airlineIATA: airline_iata, airlineICAO: airline_icao,
                        aircraftICAO: aircraft_icao, departureIATA: dep_iata, departureICAO: dep_icao,
                        arrivalIATA: arr_iata, arrivalICAO: arr_icao, coordinate: coordinate,
                        altitudeMeters: alt.flatMap { $0.isFinite ? $0 : nil },
                        headingDegrees: dir.flatMap { $0.isFinite ? Geo.normalizedBearing($0) : nil },
                        groundSpeedKmh: speed.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
                        verticalSpeedKmh: v_speed.flatMap { $0.isFinite ? $0 : nil },
                        squawk: squawk, status: status,
                        updated: updated.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil })
    }
}

struct FlightDetailDTO: Decodable, Sendable {
    var base: FlightDTO
    var dep_terminal, dep_gate, arr_terminal, arr_gate, arr_baggage: String?
    var dep_time_ts, dep_estimated_ts, dep_actual_ts, arr_time_ts, arr_estimated_ts, arr_actual_ts: Double?
    var dep_time_utc, dep_estimated_utc, dep_actual_utc, arr_time_utc, arr_estimated_utc, arr_actual_utc: String?
    var duration, dep_delayed, arr_delayed: Double?
    var model, manufacturer, msn, engine, type: String?
    var engine_count, built, age: Double?
    var cs_flight_iata, cs_airline_iata: String?

    enum CodingKeys: String, CodingKey {
        case dep_terminal, dep_gate, arr_terminal, arr_gate, arr_baggage
        case dep_time_ts, dep_estimated_ts, dep_actual_ts, arr_time_ts, arr_estimated_ts, arr_actual_ts
        case dep_time_utc, dep_estimated_utc, dep_actual_utc, arr_time_utc, arr_estimated_utc, arr_actual_utc
        case duration, dep_delayed, arr_delayed, model, manufacturer, msn, engine, type, engine_count, built, age
        case cs_flight_iata, cs_airline_iata
    }

    init(from decoder: Decoder) throws {
        base = try FlightDTO(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dep_terminal = c.flexString(.dep_terminal); dep_gate = c.flexString(.dep_gate)
        arr_terminal = c.flexString(.arr_terminal); arr_gate = c.flexString(.arr_gate)
        arr_baggage = c.flexString(.arr_baggage)
        dep_time_ts = c.flexDouble(.dep_time_ts); dep_estimated_ts = c.flexDouble(.dep_estimated_ts)
        dep_actual_ts = c.flexDouble(.dep_actual_ts)
        arr_time_ts = c.flexDouble(.arr_time_ts); arr_estimated_ts = c.flexDouble(.arr_estimated_ts)
        arr_actual_ts = c.flexDouble(.arr_actual_ts)
        dep_time_utc = c.flexString(.dep_time_utc); dep_estimated_utc = c.flexString(.dep_estimated_utc)
        dep_actual_utc = c.flexString(.dep_actual_utc)
        arr_time_utc = c.flexString(.arr_time_utc); arr_estimated_utc = c.flexString(.arr_estimated_utc)
        arr_actual_utc = c.flexString(.arr_actual_utc)
        duration = c.flexDouble(.duration); dep_delayed = c.flexDouble(.dep_delayed); arr_delayed = c.flexDouble(.arr_delayed)
        model = c.flexString(.model); manufacturer = c.flexString(.manufacturer); msn = c.flexString(.msn)
        engine = c.flexString(.engine); type = c.flexString(.type)
        engine_count = c.flexDouble(.engine_count); built = c.flexDouble(.built); age = c.flexDouble(.age)
        cs_flight_iata = c.flexString(.cs_flight_iata); cs_airline_iata = c.flexString(.cs_airline_iata)
    }

    func toDetail(fetchedAt: Date) -> FlightDetail {
        let b = base
        return FlightDetail(
            flightIATA: b.flight_iata?.nilIfBlank, flightICAO: b.flight_icao?.nilIfBlank, flightNumber: b.flight_number?.nilIfBlank,
            airlineIATA: b.airline_iata?.nilIfBlank, airlineICAO: b.airline_icao?.nilIfBlank,
            registration: b.reg_number?.nilIfBlank, hex: b.hex?.nilIfBlank, aircraftICAO: b.aircraft_icao?.nilIfBlank,
            model: model?.nilIfBlank, manufacturer: manufacturer?.nilIfBlank, msn: msn?.nilIfBlank,
            engine: engine?.nilIfBlank, engineCount: engine_count.map { Int($0) }, builtYear: built.map { Int($0) },
            ageYears: age,
            departure: .init(iata: b.dep_iata?.nilIfBlank, icao: b.dep_icao?.nilIfBlank,
                             terminal: dep_terminal?.nilIfBlank, gate: dep_gate?.nilIfBlank, baggage: nil,
                             scheduled: Self.date(ts: dep_time_ts, utc: dep_time_utc),
                             estimated: Self.date(ts: dep_estimated_ts, utc: dep_estimated_utc),
                             actual: Self.date(ts: dep_actual_ts, utc: dep_actual_utc),
                             delayMinutes: dep_delayed.map { Int($0) }),
            arrival: .init(iata: b.arr_iata?.nilIfBlank, icao: b.arr_icao?.nilIfBlank,
                           terminal: arr_terminal?.nilIfBlank, gate: arr_gate?.nilIfBlank, baggage: arr_baggage?.nilIfBlank,
                           scheduled: Self.date(ts: arr_time_ts, utc: arr_time_utc),
                           estimated: Self.date(ts: arr_estimated_ts, utc: arr_estimated_utc),
                           actual: Self.date(ts: arr_actual_ts, utc: arr_actual_utc),
                           delayMinutes: arr_delayed.map { Int($0) }),
            durationMinutes: duration.map { Int($0) },
            status: b.status?.nilIfBlank,
            position: b.toAircraft(),
            fetchedAt: fetchedAt)
    }

    /// Prefers the UNIX timestamp; falls back to the "yyyy-MM-dd HH:mm" UTC string. Never uses local-time fields.
    static func date(ts: Double?, utc: String?) -> Date? {
        if let ts, ts > 0 { return Date(timeIntervalSince1970: ts) }
        guard let utc = utc?.nilIfBlank else { return nil }
        return utcFormatter.date(from: utc)
    }

    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
}

struct APIErrorDTO: Decodable, Sendable {
    struct Body: Decodable, Sendable { var message: String?; var code: String? }
    var error: Body
}

// MARK: - Domain model

public struct FlightDetail: Codable, Hashable, Sendable {
    public struct Endpoint: Codable, Hashable, Sendable {
        public var iata, icao, terminal, gate, baggage: String?
        public var scheduled, estimated, actual: Date?
        public var delayMinutes: Int?
        public var code: String? { iata ?? icao }

        public init(iata: String? = nil, icao: String? = nil, terminal: String? = nil, gate: String? = nil, baggage: String? = nil,
                    scheduled: Date? = nil, estimated: Date? = nil, actual: Date? = nil, delayMinutes: Int? = nil) {
            self.iata = iata; self.icao = icao; self.terminal = terminal; self.gate = gate; self.baggage = baggage
            self.scheduled = scheduled; self.estimated = estimated; self.actual = actual; self.delayMinutes = delayMinutes
        }
    }

    public var flightIATA, flightICAO, flightNumber: String?
    public var airlineIATA, airlineICAO: String?
    public var registration, hex, aircraftICAO: String?
    /// Full model name as returned by AirLabs (e.g. "Airbus A321-100/200 Ceo").
    public var model, manufacturer, msn, engine: String?
    public var engineCount, builtYear: Int?
    public var ageYears: Double?
    public var departure: Endpoint
    public var arrival: Endpoint
    public var durationMinutes: Int?
    public var status: String?
    /// Live position if the flight is airborne and AirLabs included it.
    public var position: Aircraft?
    public var fetchedAt: Date

    public var flightStatus: FlightStatus { FlightStatus(raw: status) }

    public init(flightIATA: String? = nil, flightICAO: String? = nil, flightNumber: String? = nil,
                airlineIATA: String? = nil, airlineICAO: String? = nil, registration: String? = nil, hex: String? = nil,
                aircraftICAO: String? = nil, model: String? = nil, manufacturer: String? = nil, msn: String? = nil,
                engine: String? = nil, engineCount: Int? = nil, builtYear: Int? = nil, ageYears: Double? = nil,
                departure: Endpoint, arrival: Endpoint, durationMinutes: Int? = nil, status: String? = nil,
                position: Aircraft? = nil, fetchedAt: Date) {
        self.flightIATA = flightIATA; self.flightICAO = flightICAO; self.flightNumber = flightNumber
        self.airlineIATA = airlineIATA; self.airlineICAO = airlineICAO; self.registration = registration; self.hex = hex
        self.aircraftICAO = aircraftICAO; self.model = model; self.manufacturer = manufacturer; self.msn = msn
        self.engine = engine; self.engineCount = engineCount; self.builtYear = builtYear; self.ageYears = ageYears
        self.departure = departure; self.arrival = arrival; self.durationMinutes = durationMinutes; self.status = status
        self.position = position; self.fetchedAt = fetchedAt
    }

    /// Arrival time to count down to. Only real AirLabs times are used — never a speed/distance estimate.
    /// `isEstimate == false` means only the scheduled time is known, and the UI must say so.
    public var arrivalForCountdown: (date: Date, isEstimate: Bool)? {
        if let e = arrival.estimated { return (e, true) }
        if let s = arrival.scheduled { return (s, false) }
        return nil
    }
}

public enum FlightQuery: Hashable, Sendable {
    case hex(String), registration(String), flightIATA(String), flightICAO(String), flightNumber(String)

    var parameter: (name: String, value: String) {
        switch self {
        case .hex(let v): ("hex", v.lowercased())
        case .registration(let v): ("reg_number", v.uppercased())
        case .flightIATA(let v): ("flight_iata", v.uppercased())
        case .flightICAO(let v): ("flight_icao", v.uppercased())
        case .flightNumber(let v): ("flight_number", v)
        }
    }
}

public enum FlightIdentifier: Hashable, Sendable {
    case iata(String), icao(String)
}

// MARK: - Tolerant decoding helpers

extension KeyedDecodingContainer {
    func flexString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return String(d) }
        return nil
    }

    func flexDouble(_ key: Key) -> Double? {
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            return Double(s.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}
