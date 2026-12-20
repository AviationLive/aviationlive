import Foundation

public enum RequestKind: String, Codable, Sendable {
    /// Background/automatic refreshes (tracking, auto-loads). Limited by the automatic share.
    case automatic
    /// User-initiated (refresh button, search, details).
    case manual
}

public enum AirLabsEndpoint: String, Codable, Sendable, CaseIterable {
    case flights, flight, ping
}

/// Limits applied to outgoing AirLabs calls.
public struct QuotaPolicy: Equatable, Sendable {
    public var monthlyLimit: Int
    public var dailyLimit: Int
    public var automaticDailyLimit: Int
    public var resetDay: Int
    public static let planAllowance = AppSettings.planMonthlyAllowance

    public init(monthlyLimit: Int, dailyLimit: Int, automaticDailyLimit: Int, resetDay: Int) {
        self.monthlyLimit = min(monthlyLimit, Self.planAllowance)
        self.dailyLimit = dailyLimit
        self.automaticDailyLimit = automaticDailyLimit
        self.resetDay = min(max(resetDay, 1), 28)
    }

    public init(_ s: AppSettings) {
        self.init(monthlyLimit: s.monthlyRequestLimit, dailyLimit: s.dailyRequestLimit,
                  automaticDailyLimit: s.autoTrackingDailyLimit, resetDay: s.quotaResetDay)
    }
}

public enum QuotaDenial: Equatable, Sendable {
    case monthlyLimitReached(limit: Int, resetsAt: Date)
    case dailyLimitReached(limit: Int)
    case automaticBudgetReached(limit: Int)
    case pausedByAirLabs(until: Date, reason: String)

    public var message: String {
        switch self {
        case .monthlyLimitReached(let limit, let resetsAt):
            "Monthly limit of \(limit) calls reached. Requests resume after the reset on \(resetsAt.formatted(date: .abbreviated, time: .omitted))."
        case .dailyLimitReached(let limit):
            "Today's limit of \(limit) calls is used up. Requests resume tomorrow."
        case .automaticBudgetReached(let limit):
            "Automatic refreshes stopped: today's automatic share of \(limit) calls is used up. Manual refresh and search still work."
        case .pausedByAirLabs(let until, let reason):
            "\(reason) Requests resume \(until.formatted(date: .omitted, time: .shortened))."
        }
    }
}

public struct DayUsage: Codable, Equatable, Sendable {
    public var total = 0
    public var automatic = 0
    public var manual = 0
    public var failed = 0
    public var byEndpoint: [String: Int] = [:]
    public init() {}
}

/// Persistent usage record. Per-day buckets keyed "yyyy-MM-dd" in the device calendar.
public struct QuotaLedger: Codable, Equatable, Sendable {
    public var days: [String: DayUsage] = [:]
    /// Calls made outside this app (entered by the user from the AirLabs dashboard), per period start day key.
    public var externalUsage: [String: Int] = [:]
    public var pausedUntil: Date?
    public var pauseReason: String?
    public init() {}
}

public struct QuotaStatus: Equatable, Sendable {
    public var periodStart: Date
    public var nextReset: Date
    public var usedThisPeriod: Int
    public var usedByApp: Int
    public var externalUsage: Int
    public var usedToday: Int
    public var automaticToday: Int
    public var failedThisPeriod: Int
    public var byEndpoint: [AirLabsEndpoint: Int]
    public var policy: QuotaPolicy
    public var pausedUntil: Date?
    public var pauseReason: String?

    public var remainingThisPeriod: Int { max(0, policy.monthlyLimit - usedThisPeriod) }
    public var remainingToday: Int { max(0, min(policy.dailyLimit - usedToday, remainingThisPeriod)) }
    public var remainingAutomaticToday: Int { max(0, min(policy.automaticDailyLimit - automaticToday, remainingToday)) }
    /// Share of the 1,000-call plan used.
    public var fractionOfPlanUsed: Double { Double(usedThisPeriod) / Double(QuotaPolicy.planAllowance) }
}

/// Period arithmetic for a monthly allowance that resets on `resetDay` at local midnight.
public struct QuotaCalendar: Sendable {
    public var calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    public func dayKey(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public func periodStart(containing date: Date, resetDay: Int) -> Date {
        let c = calendar.dateComponents([.year, .month], from: date)
        let thisMonth = calendar.date(from: DateComponents(year: c.year, month: c.month, day: resetDay))!
        if thisMonth <= date { return thisMonth }
        return calendar.date(byAdding: .month, value: -1, to: thisMonth)!
    }

    public func nextReset(after date: Date, resetDay: Int) -> Date {
        calendar.date(byAdding: .month, value: 1, to: periodStart(containing: date, resetDay: resetDay))!
    }
}

public protocol QuotaStorage: Sendable {
    func load() -> Data?
    func save(_ data: Data)
}

/// JSON file storage, written atomically.
public struct FileQuotaStorage: QuotaStorage {
    public let url: URL
    public init(url: URL) { self.url = url }
    public func load() -> Data? { try? Data(contentsOf: url) }
    public func save(_ data: Data) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

public final class InMemoryQuotaStorage: QuotaStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    public init(data: Data? = nil) { self.data = data }
    public func load() -> Data? { lock.withLock { data } }
    public func save(_ d: Data) { lock.withLock { data = d } }
}

/// Counts every AirLabs call **before** it is sent and refuses calls that would exceed a limit.
/// Failed calls stay counted (AirLabs may have billed them).
public actor QuotaManager {
    private var ledger: QuotaLedger
    private let storage: QuotaStorage
    private let cal: QuotaCalendar
    private let now: @Sendable () -> Date

    public init(storage: QuotaStorage, calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.storage = storage
        self.cal = QuotaCalendar(calendar: calendar)
        self.now = now
        self.ledger = storage.load().flatMap { try? JSONDecoder().decode(QuotaLedger.self, from: $0) } ?? QuotaLedger()
    }

    public func status(policy: QuotaPolicy) -> QuotaStatus {
        let t = now()
        let start = cal.periodStart(containing: t, resetDay: policy.resetDay)
        let next = cal.nextReset(after: t, resetDay: policy.resetDay)
        let startKey = cal.dayKey(start), nextKey = cal.dayKey(next)
        var used = 0, failed = 0
        var byEndpoint: [AirLabsEndpoint: Int] = [:]
        for (key, d) in ledger.days where key >= startKey && key < nextKey {
            used += d.total; failed += d.failed
            for (e, n) in d.byEndpoint { if let ep = AirLabsEndpoint(rawValue: e) { byEndpoint[ep, default: 0] += n } }
        }
        let external = ledger.externalUsage[startKey] ?? 0
        let today = ledger.days[cal.dayKey(t)] ?? DayUsage()
        let paused = (ledger.pausedUntil ?? .distantPast) > t
        return QuotaStatus(periodStart: start, nextReset: next, usedThisPeriod: used + external, usedByApp: used,
                           externalUsage: external, usedToday: today.total, automaticToday: today.automatic,
                           failedThisPeriod: failed, byEndpoint: byEndpoint, policy: policy,
                           pausedUntil: paused ? ledger.pausedUntil : nil, pauseReason: paused ? ledger.pauseReason : nil)
    }

    /// Checks limits without recording anything.
    public func check(calls: Int = 1, kind: RequestKind, policy: QuotaPolicy) -> QuotaDenial? {
        let s = status(policy: policy)
        if let until = s.pausedUntil { return .pausedByAirLabs(until: until, reason: s.pauseReason ?? "AirLabs asked to pause.") }
        if s.usedThisPeriod + calls > policy.monthlyLimit { return .monthlyLimitReached(limit: policy.monthlyLimit, resetsAt: s.nextReset) }
        if s.usedToday + calls > policy.dailyLimit { return .dailyLimitReached(limit: policy.dailyLimit) }
        if kind == .automatic && s.automaticToday + calls > policy.automaticDailyLimit {
            return .automaticBudgetReached(limit: policy.automaticDailyLimit)
        }
        return nil
    }

    /// Records one call if allowed; throws `AirLabsError.quotaExhausted` otherwise. Call immediately before sending.
    public func reserve(_ endpoint: AirLabsEndpoint, kind: RequestKind, policy: QuotaPolicy) throws(AirLabsError) {
        if let denial = check(calls: 1, kind: kind, policy: policy) { throw .quotaExhausted(denial) }
        let key = cal.dayKey(now())
        var d = ledger.days[key] ?? DayUsage()
        d.total += 1
        if kind == .automatic { d.automatic += 1 } else { d.manual += 1 }
        d.byEndpoint[endpoint.rawValue, default: 0] += 1
        ledger.days[key] = d
        persist()
    }

    /// Marks that a reserved call failed. The call stays counted.
    public func recordFailure() {
        let key = cal.dayKey(now())
        ledger.days[key, default: DayUsage()].failed += 1
        persist()
    }

    /// Pauses all requests until `until` (used when AirLabs reports a rate limit).
    public func pause(until: Date, reason: String) {
        ledger.pausedUntil = until
        ledger.pauseReason = reason
        persist()
    }

    public func clearPause() {
        ledger.pausedUntil = nil
        ledger.pauseReason = nil
        persist()
    }

    /// Calls already used this period outside this app (from the AirLabs dashboard).
    public func setExternalUsage(_ calls: Int, policy: QuotaPolicy) {
        let key = cal.dayKey(cal.periodStart(containing: now(), resetDay: policy.resetDay))
        ledger.externalUsage[key] = max(0, calls)
        persist()
    }

    public func nextReset(policy: QuotaPolicy) -> Date { cal.nextReset(after: now(), resetDay: policy.resetDay) }

    private func persist() {
        // Keep ~3 months of buckets.
        let cutoff = cal.dayKey(now().addingTimeInterval(-95 * 86_400))
        ledger.days = ledger.days.filter { $0.key >= cutoff }
        ledger.externalUsage = ledger.externalUsage.filter { $0.key >= cutoff }
        if let data = try? JSONEncoder().encode(ledger) { storage.save(data) }
    }
}

/// Decides whether an automatic refresh is worthwhile. Manual refreshes bypass this.
public enum RefreshPolicy {
    public static func shouldAutoRefresh(lastFetch: Date?, lastCenter: Coordinate?, now: Date, center: Coordinate,
                                         interval: TimeInterval, radiusMeters: Double) -> Bool {
        guard let lastFetch, let lastCenter else { return true }
        if now.timeIntervalSince(lastFetch) >= interval { return true }
        // Moved far enough that the old area no longer covers a good part of the new one.
        return Geo.distanceMeters(lastCenter, center) > radiusMeters / 3
    }
}
