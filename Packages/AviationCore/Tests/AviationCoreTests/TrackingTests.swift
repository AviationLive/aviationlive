import Foundation
import Testing
@testable import AviationCore

@Suite("Tracking engine")
struct TrackingTests {
    let origin = Coordinate(latitude: 60, longitude: 25)
    let criteria = AircraftFilterCriteria(minAltitudeMeters: 300, maxAltitudeMeters: 12_000, radiusMeters: 30_000)
    let t0 = Date(timeIntervalSince1970: 2_000_000)

    func plane(_ hex: String, km: Double, alt: Double? = 5_000, bearing: Double = 45, at t: Date? = nil, status: String? = "en-route") -> Aircraft {
        Aircraft(hex: hex, flightIATA: hex.uppercased(), coordinate: Geo.destination(from: origin, bearingDegrees: bearing, distanceMeters: km * 1000),
                 altitudeMeters: alt, status: status, updated: t ?? t0)
    }

    func rank(_ a: [Aircraft]) -> [RankedAircraft] { AircraftRanking.rank(a, from: origin, criteria: criteria) }

    func auto() -> TrackingEngine { var e = TrackingEngine(); e.setAutomaticEnabled(true, now: t0); return e }

    @Test func picksNearestEligible() {
        var e = auto()
        e.update(with: rank([plane("far", km: 20), plane("near", km: 5), plane("low", km: 1, alt: 100)]), criteria: criteria, now: t0)
        #expect(e.target?.aircraft.hex == "near")
        #expect(e.lastEvent == .started(callsign: "NEAR", automatic: true))
    }

    @Test func doesNotSwitchWhenAnotherBecomesCloser() {
        var e = auto()
        e.update(with: rank([plane("a", km: 5), plane("b", km: 8)]), criteria: criteria, now: t0)
        // b is now much closer, but a still qualifies: keep a.
        let t1 = t0.addingTimeInterval(300)
        e.update(with: rank([plane("a", km: 12, at: t1), plane("b", km: 1, at: t1)]), criteria: criteria, now: t1)
        #expect(e.target?.aircraft.hex == "a")
    }

    @Test func hysteresisAtBoundaries() {
        var e = auto()
        e.update(with: rank([plane("a", km: 29)]), criteria: criteria, now: t0)
        #expect(e.target?.aircraft.hex == "a")
        let t1 = t0.addingTimeInterval(60)
        // Slightly outside radius (31 km < 30 + 3 km margin) and slightly below min altitude (250 m > 300 − 152 m): kept.
        e.update(with: rank([plane("a", km: 31, alt: 250, at: t1)]), criteria: criteria, now: t1)
        #expect(e.target?.aircraft.hex == "a")
        // Clearly outside: released, and nothing else to pick.
        let t2 = t1.addingTimeInterval(60)
        e.update(with: rank([plane("a", km: 40, at: t2)]), criteria: criteria, now: t2)
        #expect(e.target == nil)
        #expect(e.lastEvent == .noCandidate)
    }

    @Test func releasesWhenIneligibleAndPicksNext() {
        var e = auto()
        e.update(with: rank([plane("a", km: 5), plane("b", km: 10)]), criteria: criteria, now: t0)
        let t1 = t0.addingTimeInterval(300)
        e.update(with: rank([plane("a", km: 5, alt: 13_000, at: t1), plane("b", km: 10, at: t1)]), criteria: criteria, now: t1)
        #expect(e.target?.aircraft.hex == "b")
        #expect(e.lastEvent == .started(callsign: "B", automatic: true))
    }

    @Test func toleratesBriefDisappearanceThenReleases() {
        var e = auto()
        e.update(with: rank([plane("a", km: 5), plane("b", km: 10)]), criteria: criteria, now: t0)
        var t = t0
        for i in 1...2 {
            t = t.addingTimeInterval(120)
            e.update(with: rank([plane("b", km: 10, at: t)]), criteria: criteria, now: t)
            #expect(e.target?.aircraft.hex == "a")
            #expect(e.target?.missedRefreshes == i)
        }
        // Back again: reacquired.
        t = t.addingTimeInterval(120)
        e.update(with: rank([plane("a", km: 6, at: t), plane("b", km: 10, at: t)]), criteria: criteria, now: t)
        #expect(e.lastEvent == .reacquired(callsign: "A") && e.target?.missedRefreshes == 0)
        // Gone for 3 refreshes: released, b takes over.
        for _ in 1...3 {
            t = t.addingTimeInterval(120)
            e.update(with: rank([plane("b", km: 10, at: t)]), criteria: criteria, now: t)
        }
        #expect(e.target?.aircraft.hex == "b")
    }

    @Test func staleSignalCountsAsMissing() {
        var e = auto()
        let sig = t0.addingTimeInterval(-500)   // signal 500 s old: still acceptable
        e.update(with: rank([plane("a", km: 5, at: sig)]), criteria: criteria, now: t0)
        #expect(e.target?.aircraft.hex == "a")
        let t1 = t0.addingTimeInterval(120)     // same signal, now 620 s old: counts as missing, within grace
        e.update(with: rank([plane("a", km: 5, at: sig)]), criteria: criteria, now: t1)
        #expect(e.target?.isSignalLost == true)
        #expect(e.lastEvent == .signalLost(callsign: "A"))
    }

    @Test func staleAircraftAreNotPicked() {
        var e = auto()
        let now = t0.addingTimeInterval(1_200)
        e.update(with: rank([plane("old", km: 2, at: t0), plane("fresh", km: 9, at: now)]), criteria: criteria, now: now)
        #expect(e.target?.aircraft.hex == "fresh")
    }

    @Test func landedIsReleased() {
        var e = auto()
        e.update(with: rank([plane("a", km: 5)]), criteria: criteria, now: t0)
        let t1 = t0.addingTimeInterval(60)
        e.update(with: rank([plane("a", km: 5, at: t1, status: "landed")]), criteria: criteria, now: t1)
        #expect(e.target == nil)
    }

    @Test func manualHasPriorityAndIsNeverReplaced() {
        var e = auto()
        e.update(with: rank([plane("a", km: 5)]), criteria: criteria, now: t0)
        e.trackManually(plane("m", km: 80, alt: 500), now: t0)   // outside filters — still tracked
        #expect(e.mode == .manual && e.target?.aircraft.hex == "m")
        let t1 = t0.addingTimeInterval(60)
        e.update(with: rank([plane("a", km: 1, at: t1), plane("m", km: 85, alt: 400, at: t1)]), criteria: criteria, now: t1)
        #expect(e.target?.aircraft.hex == "m")
        // Absent from area data many times: unaffected (the flight may simply be elsewhere).
        var t = t1
        for _ in 0..<5 { t = t.addingTimeInterval(120); e.update(with: rank([plane("a", km: 1, at: t)]), criteria: criteria, now: t) }
        #expect(e.target?.aircraft.hex == "m" && e.target?.isSignalLost == false)
        // Toggling automatic off/on does not touch manual mode.
        e.setAutomaticEnabled(false, now: t)
        #expect(e.mode == .manual)
    }

    @Test func stopReturnsToAutomatic() {
        var e = auto()
        e.trackManually(plane("m", km: 5), now: t0)
        e.stop(automaticEnabled: true, now: t0)
        #expect(e.mode == .automatic && e.target == nil)
        e.update(with: rank([plane("a", km: 3)]), criteria: criteria, now: t0)
        #expect(e.target?.aircraft.hex == "a")
    }

    @Test func disablingAutomaticReleases() {
        var e = auto()
        e.update(with: rank([plane("a", km: 3)]), criteria: criteria, now: t0)
        e.setAutomaticEnabled(false, now: t0)
        #expect(e.mode == .off && e.target == nil)
        #expect(e.lastEvent == .released(callsign: "A", reason: .automaticTrackingDisabled))
    }

    @Test func pollingBackoff() {
        let now = t0
        #expect(PollingSchedule.delay(baseInterval: 300, consecutiveEmptyRefreshes: 0, lastFetch: nil, now: now) == 0)
        #expect(PollingSchedule.delay(baseInterval: 300, consecutiveEmptyRefreshes: 0, lastFetch: now, now: now) == 300)
        #expect(PollingSchedule.delay(baseInterval: 300, consecutiveEmptyRefreshes: 2, lastFetch: now, now: now) == 600)
        #expect(PollingSchedule.delay(baseInterval: 300, consecutiveEmptyRefreshes: 9, lastFetch: now, now: now) == 1_200)
        #expect(PollingSchedule.delay(baseInterval: 300, consecutiveEmptyRefreshes: 0, lastFetch: now.addingTimeInterval(-400), now: now) == 0)
    }

    // MARK: Manual targets (Phase 4)

    @Test func manualTargetedQueryUpdatesAndCountsMisses() {
        var e = TrackingEngine()
        e.trackManually(plane("m", km: 300), now: t0)
        let t1 = t0.addingTimeInterval(300)
        e.updateManualTarget(found: plane("m", km: 290, at: t1), now: t1)
        #expect(e.target?.lastSeenAt == t1 && e.target?.missedRefreshes == 0)
        let t2 = t1.addingTimeInterval(300)
        e.updateManualTarget(found: nil, now: t2)
        #expect(e.target?.isSignalLost == true && e.lastEvent == .signalLost(callsign: "M"))
        let t3 = t2.addingTimeInterval(300)
        e.updateManualTarget(found: plane("m", km: 280, at: t3), now: t3)
        #expect(e.lastEvent == .reacquired(callsign: "M") && e.target?.isActive == true)
    }

    @Test func manualEndsAfterLongDisappearance() {
        var e = TrackingEngine()
        e.trackManually(plane("m", km: 10), now: t0)
        var t = t0
        for _ in 0..<6 { t = t.addingTimeInterval(300); e.updateManualTarget(found: nil, now: t) }   // 30 min
        #expect(e.target?.isActive == true)
        t = t.addingTimeInterval(300)
        e.updateManualTarget(found: nil, now: t)
        #expect(e.target?.ended == .disappeared(lastSeen: t0))
        #expect(e.mode == .manual && e.target?.aircraft.hex == "m")   // kept visible, not replaced
        // Ended targets ignore further data.
        e.updateManualTarget(found: plane("m", km: 5, at: t), now: t)
        #expect(e.target?.isActive == false)
    }

    @Test func manualLandedEnds() {
        var e = TrackingEngine()
        e.trackManually(plane("m", km: 10), now: t0)
        let t1 = t0.addingTimeInterval(60)
        e.updateManualTarget(found: plane("m", km: 2, alt: 0, at: t1, status: "landed"), now: t1)
        #expect(e.target?.ended == .landed(arrival: nil))
        if case .ended(let c, _)? = e.lastEvent { #expect(c == "M") } else { Issue.record("expected ended event") }
    }

    @Test func endManualFromFlightDetails() {
        var e = TrackingEngine()
        e.trackManually(plane("m", km: 10), now: t0)
        let arrival = t0.addingTimeInterval(1_000)
        e.endManual(.landed(arrival: arrival), now: t0.addingTimeInterval(2_000))
        #expect(e.target?.ended == .landed(arrival: arrival))
        e.stop(automaticEnabled: true, now: t0)
        #expect(e.mode == .automatic && e.target == nil)
    }

    @Test func snapshotRestore() throws {
        var e = TrackingEngine()
        e.trackManually(plane("m", km: 10), now: t0)
        let data = try JSONEncoder().encode(e.snapshot)
        let snap = try JSONDecoder().decode(TrackingSnapshot.self, from: data)
        let restored = TrackingEngine(restoring: snap, automaticEnabled: true, now: t0.addingTimeInterval(3_600))
        #expect(restored.mode == .manual && restored.target?.aircraft.hex == "m")
        let tooOld = TrackingEngine(restoring: snap, automaticEnabled: true, now: t0.addingTimeInterval(13 * 3_600))
        #expect(tooOld.mode == .automatic && tooOld.target == nil)
        let off = TrackingEngine(restoring: nil, automaticEnabled: false, now: t0)
        #expect(off.mode == .off)
        // Automatic targets are not persisted.
        var a = auto()
        a.update(with: rank([plane("a", km: 3)]), criteria: criteria, now: t0)
        #expect(a.snapshot.target == nil && a.snapshot.mode == .automatic)
    }
}
