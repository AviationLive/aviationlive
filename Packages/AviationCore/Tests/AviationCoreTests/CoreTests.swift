import Foundation
import Testing
@testable import AviationCore

@Suite("Units")
struct UnitTests {
    @Test func altitude() {
        #expect(abs(UnitConversion.altitude(meters: 10_000, to: .feet) - 32_808.399) < 0.01)
        #expect(UnitConversion.altitude(meters: 1234, to: .meters) == 1234)
        #expect(abs(UnitConversion.altitudeMeters(35_000, from: .feet) - 10_668) < 0.001)
    }

    @Test func speed() {
        #expect(abs(UnitConversion.speed(kmh: 926, to: .knots) - 500) < 0.001)
        #expect(abs(UnitConversion.speed(kmh: 160.9344, to: .milesPerHour) - 100) < 0.0001)
        #expect(abs(UnitConversion.speedKmh(250, from: .knots) - 463) < 0.001)
    }

    @Test func distance() {
        #expect(UnitConversion.distance(meters: 1852, to: .nauticalMiles) == 1)
        #expect(UnitConversion.distance(meters: 2500, to: .kilometers) == 2.5)
        #expect(abs(UnitConversion.distanceMeters(1, from: .statuteMiles) - 1609.344) < 1e-9)
    }

    @Test func roundTrips() {
        for u in AltitudeUnit.allCases { #expect(abs(UnitConversion.altitudeMeters(UnitConversion.altitude(meters: 777, to: u), from: u) - 777) < 1e-9) }
        for u in SpeedUnit.allCases { #expect(abs(UnitConversion.speedKmh(UnitConversion.speed(kmh: 777, to: u), from: u) - 777) < 1e-9) }
        for u in DistanceUnit.allCases { #expect(abs(UnitConversion.distanceMeters(UnitConversion.distance(meters: 777, to: u), from: u) - 777) < 1e-9) }
    }

    @Test func formatting() {
        let f = AviationFormatter(locale: Locale(identifier: "en_US"))
        #expect(f.altitude(meters: 10_668) == "35,000 ft")
        #expect(f.altitude(meters: 11_278) == "37,000 ft")    // 37,001.3 ft → 25 ft steps
        #expect(f.altitude(meters: 1_067) == "3,500 ft")
        #expect(AviationFormatter(altitudeUnit: .meters, locale: Locale(identifier: "en_US")).altitude(meters: 11_278) == "11,278 m")
        #expect(f.speed(kmh: 926) == "500 kt")
        #expect(f.distance(meters: 1852 * 12.34) == "12.3 NM")
        #expect(f.distance(meters: 1852 * 250) == "250 NM")
        #expect(f.heading(5) == "005°")
        #expect(f.heading(360) == "000°")
        #expect(f.altitude(meters: nil) == nil)
        #expect(f.speed(kmh: .nan) == nil)
        // 1,000 ft/min = 304.8 m/min = 18.288 km/h
        #expect(f.verticalSpeed(kmh: 18.288) == "+1,000 ft/min")
    }
}

@Suite("Geo")
struct GeoTests {
    let hel = Coordinate(latitude: 60.3172, longitude: 24.9633)
    let jfk = Coordinate(latitude: 40.6398, longitude: -73.7789)

    @Test func haversineKnownDistance() {
        // HEL–JFK great circle ≈ 6,620 km
        let d = Geo.distanceMeters(hel, jfk) / 1000
        #expect(abs(d - 6620) < 15)
        #expect(Geo.distanceMeters(hel, hel) == 0)
        // 1 minute of latitude ≈ 1 NM
        let oneMinute = Geo.distanceMeters(Coordinate(latitude: 0, longitude: 0), Coordinate(latitude: 1.0 / 60, longitude: 0))
        #expect(abs(oneMinute - 1853) < 3)
    }

    @Test func destinationInvertsDistanceAndBearing() {
        let p = Geo.destination(from: hel, bearingDegrees: 73, distanceMeters: 50_000)
        #expect(abs(Geo.distanceMeters(hel, p) - 50_000) < 1)
        #expect(abs(Geo.bearingDegrees(from: hel, to: p) - 73) < 0.1)
    }

    @Test func antimeridianDistance() {
        let a = Coordinate(latitude: 0, longitude: 179.9), b = Coordinate(latitude: 0, longitude: -179.9)
        #expect(Geo.distanceMeters(a, b) < 25_000)
    }

    @Test func bboxRegular() throws {
        let boxes = BoundingBox.boxes(around: hel, radiusMeters: 46_300)
        #expect(boxes.count == 1)
        let b = try #require(boxes.first)
        #expect(b.south < hel.latitude && b.north > hel.latitude)
        // Longitude span widens with latitude: at 60°N it is ~2× the latitude span.
        #expect(abs((b.east - b.west) / (b.north - b.south) - 2) < 0.05)
        // Every point on the circle is inside the box.
        for brg in stride(from: 0.0, to: 360, by: 15) {
            #expect(b.contains(Geo.destination(from: hel, bearingDegrees: brg, distanceMeters: 46_000)))
        }
        #expect(b.apiValue.split(separator: ",").count == 4)
    }

    @Test func bboxAntimeridianSplits() {
        let fiji = Coordinate(latitude: -17.75, longitude: 179.9)
        let boxes = BoundingBox.boxes(around: fiji, radiusMeters: 50_000)
        #expect(boxes.count == 2)
        #expect(boxes.allSatisfy { $0.west <= $0.east && $0.west >= -180 && $0.east <= 180 })
        let across = Geo.destination(from: fiji, bearingDegrees: 90, distanceMeters: 40_000)
        #expect(across.longitude < 0)
        #expect(boxes.contains { $0.contains(across) })
    }

    @Test func bboxPolar() {
        let boxes = BoundingBox.boxes(around: Coordinate(latitude: 89.8, longitude: 10), radiusMeters: 50_000)
        #expect(boxes.count == 1)
        #expect(boxes[0].west == -180 && boxes[0].east == 180 && boxes[0].north == 90)
    }

    @Test func regionBoxesSplit() {
        let boxes = BoundingBox.boxes(center: Coordinate(latitude: 50, longitude: -178), latitudeDelta: 4, longitudeDelta: 10)
        #expect(boxes.count == 2)
    }
}

@Suite("Ranking")
struct RankingTests {
    let origin = Coordinate(latitude: 60, longitude: 25)
    let criteria = AircraftFilterCriteria(minAltitudeMeters: 300, maxAltitudeMeters: 12_000, radiusMeters: 30_000)

    func plane(_ id: String, km: Double, alt: Double?) -> Aircraft {
        Aircraft(hex: id, coordinate: Geo.destination(from: origin, bearingDegrees: 45, distanceMeters: km * 1000), altitudeMeters: alt)
    }

    @Test func sortsAndFilters() {
        let ranked = AircraftRanking.rank([
            plane("far", km: 50, alt: 5000),
            plane("near", km: 5, alt: 5000),
            plane("low", km: 2, alt: 100),
            plane("high", km: 3, alt: 13_000),
            plane("noalt", km: 1, alt: nil),
            plane("mid", km: 10, alt: 9000),
        ], from: origin, criteria: criteria)
        #expect(ranked.map(\.aircraft.hex) == ["noalt", "low", "high", "near", "mid", "far"])
        #expect(ranked.filter(\.isEligible).map(\.aircraft.hex) == ["near", "mid"])
        #expect(ranked.first { $0.aircraft.hex == "noalt" }?.ineligibility == .unknownAltitude)
        #expect(ranked.first { $0.aircraft.hex == "low" }?.ineligibility == .belowMinimumAltitude)
        #expect(ranked.first { $0.aircraft.hex == "high" }?.ineligibility == .aboveMaximumAltitude)
        #expect(ranked.first { $0.aircraft.hex == "far" }?.ineligibility == .outsideRadius)
    }

    @Test func boundariesAreInclusive() {
        let r = AircraftRanking.rank([plane("edge", km: 10, alt: 300)], from: origin, criteria: criteria)
        #expect(r.first?.isEligible == true)
    }

    @Test func freshness() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(DataFreshness.of(now.addingTimeInterval(-60), now: now) == .current)
        #expect(DataFreshness.of(now.addingTimeInterval(-600), now: now) == .stale)
        #expect(DataFreshness.of(nil, now: now) == .unknown)
    }
}

@Suite("Model")
struct ModelTests {
    @Test func blankFieldsBecomeNil() {
        let a = Aircraft(hex: " ", registration: "", flightIATA: "AY1", coordinate: .init(latitude: 1, longitude: 1))
        #expect(a.hex == nil && a.registration == nil)
        #expect(a.callsign == "AY1")
        #expect(a.id == "iata:AY1")
    }

    @Test func unidentified() {
        let a = Aircraft(coordinate: .init(latitude: 1, longitude: 2))
        #expect(a.callsign == "Unidentified")
    }

    @Test func status() {
        #expect(FlightStatus(raw: "en-route") == .enRoute)
        #expect(FlightStatus(raw: nil).title == "Unknown")
    }

    @Test func settingsSanitizeAndDecodeTolerantly() throws {
        var s = AppSettings()
        s.minAltitudeMeters = 5000; s.maxAltitudeMeters = 1000
        s.monthlyRequestLimit = 5000; s.dailyRequestLimit = 9999; s.autoTrackingDailyLimit = 9999; s.quotaResetDay = 31
        let c = s.sanitized()
        #expect(c.maxAltitudeMeters == 5000)
        #expect(c.monthlyRequestLimit == 1000)
        #expect(c.dailyRequestLimit == 1000 && c.autoTrackingDailyLimit == 1000)
        #expect(c.quotaResetDay == 28)

        let partial = #"{"altitudeUnit":"meters"}"#.data(using: .utf8)!
        let d = try JSONDecoder().decode(AppSettings.self, from: partial)
        #expect(d.altitudeUnit == .meters)
        #expect(d.dailyRequestLimit == 30 && d.speedUnit == .knots)
    }

    @Test func mockDataIsDeterministicAndCoversEdgeCases() {
        let anchor = Coordinate(latitude: 60.2, longitude: 24.9)
        // At elapsed == cycle/2 every aircraft sits exactly on its seed position.
        let t = Date(timeIntervalSince1970: MockAircraftFactory.cycle * 1000 + MockAircraftFactory.cycle / 2)
        let a = MockAircraftFactory.aircraft(around: anchor, at: t)
        #expect(a == MockAircraftFactory.aircraft(around: anchor, at: t))
        #expect(Set(a.map(\.id)).count == a.count)
        let ranked = AircraftRanking.rank(a, from: anchor, criteria: AppSettings().filterCriteria)
        let reasons = Set(ranked.compactMap(\.ineligibility))
        #expect(reasons == [.unknownAltitude, .belowMinimumAltitude, .aboveMaximumAltitude, .outsideRadius])
        #expect(ranked.contains { DataFreshness.of($0.aircraft.updated, now: t) == .stale })
        #expect(!MockAircraftFactory.trails(around: anchor, at: t).isEmpty)
    }
}

@Suite("Trails")
struct TrailTests {
    @Test func accumulatesDedupesAndExpires() {
        var acc = TrailAccumulator()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let p0 = Coordinate(latitude: 60, longitude: 25)
        func plane(_ c: Coordinate, _ t: Date) -> Aircraft { Aircraft(hex: "a", coordinate: c, updated: t) }
        acc.ingest([plane(p0, t0)], at: t0)
        acc.ingest([plane(p0, t0)], at: t0.addingTimeInterval(30))                       // same signal: ignored
        acc.ingest([plane(Geo.destination(from: p0, bearingDegrees: 90, distanceMeters: 50), t0.addingTimeInterval(60))], at: t0.addingTimeInterval(60)) // jitter
        acc.ingest([plane(Geo.destination(from: p0, bearingDegrees: 90, distanceMeters: 5_000), t0.addingTimeInterval(120))], at: t0.addingTimeInterval(120))
        #expect(acc.coordinates(for: "hex:a").count == 2)
        acc.ingest([], at: t0.addingTimeInterval(4 * 3600))
        #expect(acc.coordinates(for: "hex:a").isEmpty)
    }
}
