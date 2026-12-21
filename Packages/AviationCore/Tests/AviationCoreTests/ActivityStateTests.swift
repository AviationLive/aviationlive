import Foundation
import Testing
@testable import AviationCore

@Suite("Live Activity state")
struct ActivityStateTests {
    let t0 = Date(timeIntervalSince1970: 2_000_000)

    func target(_ a: Aircraft, ended: ManualEndReason? = nil, missed: Int = 0) -> TrackedTarget {
        TrackedTarget(aircraft: a, startedAt: t0, lastSeenAt: t0, missedRefreshes: missed, ended: ended)
    }

    @Test func usesModelNameAndRealArrival() throws {
        let a = Aircraft(hex: "461f2a", registration: "OH-LWA", flightIATA: "AY1", airlineIATA: "AY", airlineICAO: "FIN",
                         aircraftICAO: "A359", departureIATA: "HEL", arrivalIATA: "JFK",
                         coordinate: .init(latitude: 60, longitude: 25), altitudeMeters: 10_668, groundSpeedKmh: 926, updated: t0)
        var d = FlightDetail(departure: .init(), arrival: .init(), fetchedAt: t0)
        d.model = "Airbus A350-900"
        d.arrival.estimated = t0.addingTimeInterval(6_120)
        let s = FlightActivityState.make(target: target(a), detail: d, isManual: true, isDemo: false, altitudeUnit: .feet, speedUnit: .knots)
        #expect(s.aircraftTitle == "Airbus A350-900" && s.aircraftTitleIsModelName)
        #expect(s.operatorName == "Finnair")
        #expect(s.arrival == t0.addingTimeInterval(6_120) && s.arrivalIsEstimate)
        #expect(s.departureCode == "HEL" && s.arrivalCode == "JFK")
        // Fits comfortably in ActivityKit's 4 KB limit.
        #expect(try JSONEncoder().encode(s).count < 1_024)
    }

    @Test func nothingInventedWhenDataMissing() {
        let a = Aircraft(hex: "abc123", coordinate: .init(latitude: 1, longitude: 2))
        let s = FlightActivityState.make(target: target(a), detail: nil, isManual: false, isDemo: false, altitudeUnit: .feet, speedUnit: .knots)
        #expect(s.aircraftTitle == nil && s.operatorName == nil && s.registration == nil)
        #expect(s.departureCode == nil && s.arrivalCode == nil && s.arrival == nil)
        #expect(s.altitudeMeters == nil && s.speedKmh == nil)
        #expect(s.callsign == "ABC123")
    }

    @Test func unknownAirlineShowsCodeOnly() {
        let a = Aircraft(hex: "1", airlineICAO: "ZZQ", coordinate: .init(latitude: 1, longitude: 2))
        let s = FlightActivityState.make(target: target(a), detail: nil, isManual: false, isDemo: false, altitudeUnit: .feet, speedUnit: .knots)
        #expect(s.operatorName == "ZZQ")
        #expect(AirlineDirectory.name(icao: nil, iata: "BA") == "British Airways")
    }

    @Test func scheduledArrivalIsFlagged() {
        let a = Aircraft(hex: "1", flightIATA: "XX1", coordinate: .init(latitude: 1, longitude: 2))
        var d = FlightDetail(departure: .init(), arrival: .init(), fetchedAt: t0)
        d.arrival.scheduled = t0.addingTimeInterval(3_600)
        let s = FlightActivityState.make(target: target(a), detail: d, isManual: false, isDemo: false, altitudeUnit: .feet, speedUnit: .knots)
        #expect(s.arrival != nil && !s.arrivalIsEstimate)
    }

    @Test func endedAndSignalLost() {
        let a = Aircraft(hex: "1", coordinate: .init(latitude: 1, longitude: 2))
        let lost = FlightActivityState.make(target: target(a, missed: 1), detail: nil, isManual: true, isDemo: false, altitudeUnit: .feet, speedUnit: .knots)
        #expect(lost.signalLost && lost.endedText == nil)
        let landed = FlightActivityState.make(target: target(a, ended: .landed(arrival: nil)), detail: nil, isManual: true, isDemo: false, altitudeUnit: .feet, speedUnit: .knots)
        #expect(landed.endedText == "Landed")
    }

    @Test func photoCreditOnlyWithPhoto() {
        let photo = AircraftPhoto(registration: "OH-LWA", imageURL: URL(string: "https://upload.wikimedia.org/a.jpg")!,
                                  author: "Jane", licenseName: "CC BY-SA 2.0", source: "Wikimedia Commons")
        let a = Aircraft(hex: "461f2a", registration: "OH-LWA", coordinate: .init(latitude: 60, longitude: 25))
        let t = TrackedTarget(aircraft: a, startedAt: .now, lastSeenAt: .now)
        let with = FlightActivityState.make(target: t, detail: nil, isManual: false, isDemo: false, altitudeUnit: .feet,
                                            speedUnit: .knots, photoKey: "OH-LWA", photo: photo)
        #expect(with.photoAuthor == "Jane" && with.photoLicense == "CC BY-SA 2.0")
        let without = FlightActivityState.make(target: t, detail: nil, isManual: false, isDemo: false, altitudeUnit: .feet,
                                               speedUnit: .knots, photoKey: nil, photo: photo)
        #expect(without.photoAuthor == nil && without.photoLicense == nil)
    }

    @Test func staleDateRules() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var s = FlightActivityState(callsign: "X", positionTime: now.addingTimeInterval(-60))
        #expect(s.staleDate(staleAfter: 660, now: now) == now.addingTimeInterval(600))
        s.arrival = now.addingTimeInterval(120)                    // arrival sooner than staleness → arrival
        #expect(s.staleDate(staleAfter: 660, now: now) == now.addingTimeInterval(120))
        s.arrival = now.addingTimeInterval(-10)                    // past arrival is ignored
        #expect(s.staleDate(staleAfter: 660, now: now) == now.addingTimeInterval(600))
        s.positionTime = nil                                       // no position → counted from now
        #expect(s.staleDate(staleAfter: 660, now: now) == now.addingTimeInterval(660))
        s.endedText = "Landed"
        #expect(s.staleDate(staleAfter: 660, now: now) == nil)
    }
}
