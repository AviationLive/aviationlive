import Foundation

public enum TrackingMode: String, Codable, Sendable {
    case off, automatic, manual
}

public enum ReleaseReason: Equatable, Sendable {
    case ineligible(IneligibilityReason)
    case disappeared
    case landed
    case automaticTrackingDisabled
    case replacedManually
    case stoppedByUser

    public var text: String {
        switch self {
        case .ineligible(let r): r.title.lowercased()
        case .disappeared: "no longer in the tracking data"
        case .landed: "landed"
        case .automaticTrackingDisabled: "automatic tracking turned off"
        case .replacedManually: "you chose another flight"
        case .stoppedByUser: "tracking stopped"
        }
    }
}

/// Why a manually tracked flight ended. The target stays visible so the user can see what happened.
public enum ManualEndReason: Codable, Equatable, Sendable {
    case landed(arrival: Date?)
    case disappeared(lastSeen: Date)

    public var text: String {
        switch self {
        case .landed(let arrival):
            if let arrival { "landed at \(arrival.formatted(date: .omitted, time: .shortened))" } else { "landed" }
        case .disappeared(let lastSeen):
            "no position from AirLabs since \(lastSeen.formatted(date: .omitted, time: .shortened)). It may have landed or left coverage"
        }
    }
}

public enum TrackingEvent: Equatable, Sendable {
    case started(callsign: String, automatic: Bool)
    case released(callsign: String, reason: ReleaseReason)
    case signalLost(callsign: String)
    case reacquired(callsign: String)
    case noCandidate
    case ended(callsign: String, reason: ManualEndReason)

    public var message: String {
        switch self {
        case .started(let c, let auto): auto ? "Now tracking \(c), the nearest aircraft within your filters." : "Tracking \(c)."
        case .released(let c, let r): "Stopped tracking \(c): \(r.text)."
        case .signalLost(let c): "\(c) is missing from the latest data. Keeping it for a few minutes in case it reappears."
        case .reacquired(let c): "\(c) is back in the data."
        case .noCandidate: "No aircraft within your filters right now."
        case .ended(let c, let r): "\(c) tracking ended: \(r.text)."
        }
    }
}

public struct TrackedTarget: Codable, Equatable, Sendable {
    /// Latest known state (may be old if the signal is lost).
    public var aircraft: Aircraft
    public var startedAt: Date
    /// Time of the last successful data refresh that contained this aircraft.
    public var lastSeenAt: Date
    /// Consecutive successful refreshes in which the aircraft was missing (or its signal too old).
    public var missedRefreshes: Int
    /// Set when a manual target has finished (landed or gone); polling for it stops.
    public var ended: ManualEndReason?
    public var isSignalLost: Bool { missedRefreshes > 0 }
    public var isActive: Bool { ended == nil }

    public init(aircraft: Aircraft, startedAt: Date, lastSeenAt: Date, missedRefreshes: Int = 0, ended: ManualEndReason? = nil) {
        self.aircraft = aircraft; self.startedAt = startedAt; self.lastSeenAt = lastSeenAt
        self.missedRefreshes = missedRefreshes; self.ended = ended
    }
}

/// What is persisted between launches.
public struct TrackingSnapshot: Codable, Equatable, Sendable {
    public var mode: TrackingMode
    public var target: TrackedTarget?
}

public struct TrackingConfig: Sendable {
    /// While tracked, the radius limit is widened by this fraction (at least `minRadiusHysteresisMeters`)…
    public var radiusHysteresisFraction = 0.10
    public var minRadiusHysteresisMeters = 1_852.0
    /// …and the altitude limits by this many metres (500 ft), so boundary jitter does not drop the target.
    public var altitudeHysteresisMeters = 152.4
    /// A target missing for more than this many refreshes, or longer than `signalLostGrace`, is released.
    public var maxMissedRefreshes = 2
    public var signalLostGrace: TimeInterval = 600
    /// Positions older than this are treated as missing.
    public var maxSignalAge: TimeInterval = 600
    /// A manual target with no position for this long is ended as "disappeared".
    public var manualLostAfter: TimeInterval = 30 * 60
    /// A restored manual target older than this is discarded on launch.
    public var restoreMaxAge: TimeInterval = 12 * 3600
    public init() {}
}

/// Chooses and keeps the tracked aircraft. Pure value type: the app feeds it data, it never fetches.
///
/// Automatic mode keeps its target until it leaves the (slightly widened) filters, lands, or disappears for longer
/// than the grace period — it never hops to another aircraft just because that one is momentarily closer.
/// Manual mode is never changed by automatic selection.
public struct TrackingEngine: Sendable {
    public private(set) var mode: TrackingMode
    public private(set) var target: TrackedTarget?
    public private(set) var lastEvent: TrackingEvent?
    public private(set) var lastEventAt: Date?
    public var config: TrackingConfig
    private var recentlyReleasedID: String?

    public init(mode: TrackingMode = .off, config: TrackingConfig = .init()) {
        self.mode = mode
        self.config = config
    }

    // MARK: Persistence

    public var snapshot: TrackingSnapshot {
        // Automatic targets are re-chosen from fresh data; only manual targets are worth restoring.
        TrackingSnapshot(mode: mode, target: mode == .manual ? target : nil)
    }

    /// Restores a saved state. Old or invalid manual targets fall back to automatic/off.
    public init(restoring snap: TrackingSnapshot?, automaticEnabled: Bool, now: Date, config: TrackingConfig = .init()) {
        self.init(mode: automaticEnabled ? .automatic : .off, config: config)
        guard let snap, snap.mode == .manual, let t = snap.target,
              now.timeIntervalSince(t.lastSeenAt) <= config.restoreMaxAge else { return }
        mode = .manual
        target = t
    }

    // MARK: User actions

    public mutating func setAutomaticEnabled(_ enabled: Bool, now: Date) {
        switch (mode, enabled) {
        case (.off, true): mode = .automatic
        case (.automatic, false):
            release(.automaticTrackingDisabled, now: now)
            mode = .off
        default: break   // manual tracking is unaffected
        }
    }

    public mutating func trackManually(_ aircraft: Aircraft, now: Date) {
        if let current = target, current.aircraft.id != aircraft.id {
            emit(.released(callsign: current.aircraft.callsign, reason: .replacedManually), now)
        }
        mode = .manual
        target = TrackedTarget(aircraft: aircraft, startedAt: now, lastSeenAt: now, missedRefreshes: 0)
        emit(.started(callsign: aircraft.callsign, automatic: false), now)
    }

    /// Ends manual tracking (or the current automatic target) and returns to automatic mode if enabled.
    public mutating func stop(automaticEnabled: Bool, now: Date) {
        release(.stoppedByUser, now: now)
        mode = automaticEnabled ? .automatic : .off
    }

    // MARK: Data

    /// Feed the result of a **successful** refresh. Failed refreshes must not be fed (absence would be misread).
    public mutating func update(with ranked: [RankedAircraft], criteria: AircraftFilterCriteria, now: Date) {
        switch mode {
        case .off:
            target = nil
        case .manual:
            updateManual(ranked, now: now)
        case .automatic:
            updateAutomatic(ranked, criteria: criteria, now: now)
        }
    }

    /// Area data only *refreshes* a manual target if it happens to contain it. Absence from an area says nothing
    /// (the flight may simply be elsewhere); misses are counted from the targeted query in `updateManualTarget`.
    private mutating func updateManual(_ ranked: [RankedAircraft], now: Date) {
        guard let t = target, t.isActive, let match = find(t.aircraft, in: ranked) else { return }
        updateManualTarget(found: match.aircraft, now: now)
    }

    /// Feed the result of a **successful** targeted query for the manual target (`nil` = not in AirLabs data).
    public mutating func updateManualTarget(found: Aircraft?, now: Date) {
        guard mode == .manual, var t = target, t.isActive else { return }
        if let a = found, isSignalFresh(a, now: now) {
            if a.flightStatus == .landed {
                t.aircraft = a
                target = t
                endManual(.landed(arrival: nil), now: now)
                return
            }
            if t.isSignalLost { emit(.reacquired(callsign: a.callsign), now) }
            t.aircraft = a
            t.lastSeenAt = now
            t.missedRefreshes = 0
            target = t
        } else {
            if !t.isSignalLost { emit(.signalLost(callsign: t.aircraft.callsign), now) }
            t.missedRefreshes += 1
            target = t
            if now.timeIntervalSince(t.lastSeenAt) > config.manualLostAfter {
                endManual(.disappeared(lastSeen: t.lastSeenAt), now: now)
            }
        }
    }

    /// Ends the manual target with a reason (e.g. AirLabs flight details report it landed).
    public mutating func endManual(_ reason: ManualEndReason, now: Date) {
        guard mode == .manual, var t = target, t.isActive else { return }
        t.ended = reason
        target = t
        emit(.ended(callsign: t.aircraft.callsign, reason: reason), now)
    }

    private mutating func updateAutomatic(_ ranked: [RankedAircraft], criteria: AircraftFilterCriteria, now: Date) {
        if var t = target {
            if let match = find(t.aircraft, in: ranked), isSignalFresh(match.aircraft, now: now) {
                if match.aircraft.flightStatus == .landed {
                    t.aircraft = match.aircraft; target = t
                    release(.landed, now: now)
                } else if let reason = stillIneligible(match, criteria: criteria) {
                    t.aircraft = match.aircraft; target = t
                    release(.ineligible(reason), now: now)
                } else {
                    if t.isSignalLost { emit(.reacquired(callsign: match.aircraft.callsign), now) }
                    t.aircraft = match.aircraft
                    t.lastSeenAt = now
                    t.missedRefreshes = 0
                    target = t
                    return
                }
            } else {
                if !t.isSignalLost { emit(.signalLost(callsign: t.aircraft.callsign), now) }
                t.missedRefreshes += 1
                target = t
                if t.missedRefreshes > config.maxMissedRefreshes || now.timeIntervalSince(t.lastSeenAt) > config.signalLostGrace {
                    release(.disappeared, now: now)
                } else {
                    return
                }
            }
        }
        // No target (or just released): pick the nearest eligible aircraft with a fresh signal.
        let candidate = ranked.first { r in
            r.isEligible && r.id != recentlyReleasedID && isSignalFresh(r.aircraft, now: now)
        }
        if let c = candidate {
            target = TrackedTarget(aircraft: c.aircraft, startedAt: now, lastSeenAt: now, missedRefreshes: 0)
            emit(.started(callsign: c.aircraft.callsign, automatic: true), now)
        } else if lastEvent != .noCandidate, target == nil {
            emit(.noCandidate, now)
        }
        recentlyReleasedID = nil
    }

    // MARK: Helpers

    private func find(_ a: Aircraft, in ranked: [RankedAircraft]) -> RankedAircraft? {
        ranked.first { $0.id == a.id } ?? a.hex.flatMap { hex in ranked.first { $0.aircraft.hex?.lowercased() == hex.lowercased() } }
    }

    private func isSignalFresh(_ a: Aircraft, now: Date) -> Bool {
        guard let updated = a.updated else { return true }   // no timestamp: trust the refresh time
        return now.timeIntervalSince(updated) <= config.maxSignalAge
    }

    /// Eligibility with hysteresis. Unknown altitude is not proof of ineligibility for an already tracked aircraft.
    private func stillIneligible(_ r: RankedAircraft, criteria: AircraftFilterCriteria) -> IneligibilityReason? {
        let radius = criteria.radiusMeters + max(config.minRadiusHysteresisMeters, criteria.radiusMeters * config.radiusHysteresisFraction)
        if r.distanceMeters > radius { return .outsideRadius }
        if let alt = r.aircraft.altitudeMeters {
            if alt < criteria.minAltitudeMeters - config.altitudeHysteresisMeters { return .belowMinimumAltitude }
            if alt > criteria.maxAltitudeMeters + config.altitudeHysteresisMeters { return .aboveMaximumAltitude }
        }
        return nil
    }

    private mutating func release(_ reason: ReleaseReason, now: Date) {
        guard let t = target else { return }
        emit(.released(callsign: t.aircraft.callsign, reason: reason), now)
        recentlyReleasedID = t.aircraft.id
        target = nil
    }

    private mutating func emit(_ e: TrackingEvent, _ now: Date) {
        lastEvent = e
        lastEventAt = now
    }
}

/// How long to wait before the next automatic refresh.
public enum PollingSchedule {
    /// Backs off (×2, ×4) while automatic mode keeps finding nothing, to save calls.
    public static func delay(baseInterval: TimeInterval, consecutiveEmptyRefreshes: Int, lastFetch: Date?, now: Date) -> TimeInterval {
        let multiplier = Double(1 << min(max(consecutiveEmptyRefreshes - 1, 0), 2))
        let interval = baseInterval * multiplier
        guard let lastFetch else { return 0 }
        return max(0, lastFetch.addingTimeInterval(interval).timeIntervalSince(now))
    }
}
