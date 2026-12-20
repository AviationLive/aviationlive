import Foundation

/// Deterministic demo traffic for development and tests. Clearly demo data, never shown as real.
/// Aircraft move along their heading in real time and loop every `cycle` seconds so they stay near the anchor.
public enum MockAircraftFactory {
    struct Seed {
        var hex: String, reg: String?, iata: String?, icao: String?, number: String?
        var airlineIATA: String?, airlineICAO: String?, type: String?
        var dep: String?, arr: String?
        var bearing: Double, distanceNM: Double, heading: Double?, altFt: Double?, speedKt: Double?, vsFpm: Double?
        var staleSeconds: TimeInterval = 0
        var status: String? = "en-route"
    }

    static let seeds: [Seed] = [
        Seed(hex: "4ca9f1", reg: "EI-DEMO", iata: "DM101", icao: "DMO101", number: "101", airlineIATA: "DM", airlineICAO: "DMO", type: "A320",
             dep: "HEL", arr: "LHR", bearing: 40, distanceNM: 4, heading: 250, altFt: 12_000, speedKt: 310, vsFpm: 1_500),
        Seed(hex: "3c6dd2", reg: "D-ADMO", iata: "DM202", icao: "DMO202", number: "202", airlineIATA: "DM", airlineICAO: "DMO", type: "A359",
             dep: "FRA", arr: "JFK", bearing: 130, distanceNM: 9, heading: 300, altFt: 37_000, speedKt: 480, vsFpm: 0),
        Seed(hex: "a1b2c3", reg: "N801DM", iata: "DX9", icao: "DMX9", number: "9", airlineIATA: "DX", airlineICAO: "DMX", type: "B789",
             dep: "SFO", arr: "HEL", bearing: 220, distanceNM: 14, heading: 70, altFt: 39_000, speedKt: 505, vsFpm: 0),
        Seed(hex: "461f2a", reg: "OH-DMA", iata: "DM33", icao: "DMO33", number: "33", airlineIATA: "DM", airlineICAO: "DMO", type: "AT76",
             dep: "HEL", arr: "OUL", bearing: 300, distanceNM: 6, heading: 10, altFt: 6_500, speedKt: 240, vsFpm: 900),
        Seed(hex: "4b1805", reg: "HB-DMB", iata: nil, icao: "DMS71", number: "71", airlineIATA: nil, airlineICAO: "DMS", type: "BCS3",
             dep: nil, arr: "ZRH", bearing: 80, distanceNM: 19, heading: 190, altFt: 24_000, speedKt: 410, vsFpm: -1_800),
        Seed(hex: "40621d", reg: "G-DEMO", iata: "DY410", icao: "DMY410", number: "410", airlineIATA: "DY", airlineICAO: "DMY", type: "B38M",
             dep: "OSL", arr: "AMS", bearing: 175, distanceNM: 22, heading: 140, altFt: 33_000, speedKt: 455, vsFpm: 0),
        // Missing type and route: exercises "unavailable" handling.
        Seed(hex: "471f8c", reg: nil, iata: nil, icao: nil, number: nil, airlineIATA: nil, airlineICAO: nil, type: nil,
             dep: nil, arr: nil, bearing: 15, distanceNM: 11, heading: 95, altFt: 3_500, speedKt: 140, vsFpm: nil, status: nil),
        // Unknown altitude: never eligible.
        Seed(hex: "502c4e", reg: "YL-DMC", iata: "DB55", icao: "DMB55", number: "55", airlineIATA: "DB", airlineICAO: "DMB", type: "A21N",
             dep: "RIX", arr: "CDG", bearing: 260, distanceNM: 8, heading: 225, altFt: nil, speedKt: 430, vsFpm: nil),
        // Stale signal (12 minutes old).
        Seed(hex: "06a0f3", reg: "A7-DMD", iata: "DQ7", icao: "DMQ7", number: "7", airlineIATA: "DQ", airlineICAO: "DMQ", type: "B77W",
             dep: "DOH", arr: "HEL", bearing: 340, distanceNM: 17, heading: 160, altFt: 29_000, speedKt: 470, vsFpm: -900, staleSeconds: 720),
        // On the ground: below any sensible minimum altitude.
        Seed(hex: "4ca123", reg: "EI-DMG", iata: "DM400", icao: "DMO400", number: "400", airlineIATA: "DM", airlineICAO: "DMO", type: "A320",
             dep: "HEL", arr: "ARN", bearing: 200, distanceNM: 2.5, heading: 40, altFt: 0, speedKt: 12, vsFpm: 0, status: "scheduled"),
        // Above a 45,000 ft maximum.
        Seed(hex: "ae01ce", reg: "N1DMX", iata: nil, icao: "DMX1", number: nil, airlineIATA: nil, airlineICAO: nil, type: "GLF6",
             dep: nil, arr: nil, bearing: 110, distanceNM: 3.5, heading: 280, altFt: 47_000, speedKt: 500, vsFpm: 0, status: nil),
        // Outside a 25 NM radius.
        Seed(hex: "4ca777", reg: "EI-DMH", iata: "DM88", icao: "DMO88", number: "88", airlineIATA: "DM", airlineICAO: "DMO", type: "A333",
             dep: "DUB", arr: "HEL", bearing: 60, distanceNM: 40, heading: 230, altFt: 36_000, speedKt: 470, vsFpm: 0),
    ]

    public static let cycle: TimeInterval = 300

    /// Demo aircraft around `anchor` at time `date`.
    public static func aircraft(around anchor: Coordinate, at date: Date = .now) -> [Aircraft] {
        seeds.map { make($0, anchor: anchor, at: date) }
    }

    /// Recent positions for each demo aircraft (oldest first): straight back-projection along the heading.
    public static func trails(around anchor: Coordinate, at date: Date = .now,
                              samples: Int = 10, interval: TimeInterval = 20) -> [String: [Coordinate]] {
        var out: [String: [Coordinate]] = [:]
        for a in aircraft(around: anchor, at: date) {
            guard let heading = a.headingDegrees, let kmh = a.groundSpeedKmh, kmh > 30 else { continue }
            out[a.id] = (0...samples).reversed().map { i in
                Geo.destination(from: a.coordinate, bearingDegrees: heading + 180,
                                distanceMeters: kmh / 3.6 * Double(i) * interval)
            }
        }
        return out
    }

    static func make(_ s: Seed, anchor: Coordinate, at date: Date) -> Aircraft {
        let base = Geo.destination(from: anchor, bearingDegrees: s.bearing,
                                   distanceMeters: s.distanceNM * UnitConversion.metersPerNauticalMile)
        let signalTime = date.addingTimeInterval(-s.staleSeconds)
        let elapsed = signalTime.timeIntervalSince1970.truncatingRemainder(dividingBy: cycle)
        let speedKmh = s.speedKt.map { UnitConversion.speedKmh($0, from: .knots) }
        let travelled = (speedKmh ?? 0) / 3.6 * elapsed
        let position = s.heading.map {
            Geo.destination(from: base, bearingDegrees: $0, distanceMeters: travelled - (speedKmh ?? 0) / 3.6 * cycle / 2)
        } ?? base
        return Aircraft(hex: s.hex, registration: s.reg, flightIATA: s.iata, flightICAO: s.icao, flightNumber: s.number,
                        airlineIATA: s.airlineIATA, airlineICAO: s.airlineICAO, aircraftICAO: s.type,
                        departureIATA: s.dep, arrivalIATA: s.arr, coordinate: position,
                        altitudeMeters: s.altFt.map { UnitConversion.altitudeMeters($0, from: .feet) },
                        headingDegrees: s.heading, groundSpeedKmh: speedKmh,
                        verticalSpeedKmh: s.vsFpm.map { $0 * UnitConversion.metersPerFoot * 60 / 1000 },
                        status: s.status, updated: signalTime)
    }

    static let demoModels: [String: (model: String, manufacturer: String)] = [
        "A320": ("Airbus A320", "AIRBUS"), "A359": ("Airbus A350-900", "AIRBUS"), "B789": ("Boeing 787-9", "BOEING"),
        "AT76": ("ATR 72-600", "ATR"), "BCS3": ("Airbus A220-300", "AIRBUS"), "B38M": ("Boeing 737 MAX 8", "BOEING"),
        "A21N": ("Airbus A321neo", "AIRBUS"), "B77W": ("Boeing 777-300ER", "BOEING"), "A333": ("Airbus A330-300", "AIRBUS"),
        "GLF6": ("Gulfstream G650", "GULFSTREAM"),
    ]

    /// Demo flight details: model name from the type, and an arrival time that is stable within the hour.
    public static func detail(for id: FlightIdentifier, around anchor: Coordinate, at date: Date = .now) -> FlightDetail? {
        let all = aircraft(around: anchor, at: date)
        let match: Aircraft? = switch id {
        case .iata(let v): all.first { $0.flightIATA?.uppercased() == v.uppercased() }
        case .icao(let v): all.first { $0.flightICAO?.uppercased() == v.uppercased() }
        }
        guard let a = match else { return nil }
        let seedMinutes = Double(abs(a.id.hashValueStable) % 240 + 25)
        let hourStart = (date.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let arrival = Date(timeIntervalSince1970: hourStart + seedMinutes * 60 + 3600)
        let model = a.aircraftICAO.flatMap { demoModels[$0] }
        return FlightDetail(flightIATA: a.flightIATA, flightICAO: a.flightICAO, flightNumber: a.flightNumber,
                            airlineIATA: a.airlineIATA, airlineICAO: a.airlineICAO, registration: a.registration, hex: a.hex,
                            aircraftICAO: a.aircraftICAO, model: model?.model, manufacturer: model?.manufacturer,
                            departure: .init(iata: a.departureIATA, scheduled: arrival.addingTimeInterval(-3 * 3600)),
                            arrival: .init(iata: a.arrivalIATA, scheduled: arrival.addingTimeInterval(-300), estimated: arrival),
                            durationMinutes: 180, status: a.status, position: a, fetchedAt: date)
    }
}

extension String {
    /// Deterministic across launches (unlike `hashValue`).
    var hashValueStable: Int { unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) } }
}
