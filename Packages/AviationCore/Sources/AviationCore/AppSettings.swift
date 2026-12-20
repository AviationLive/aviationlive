import Foundation

/// User preferences. Filter values are stored in canonical units (metres); the UI converts for display.
public struct AppSettings: Codable, Equatable, Sendable {
    public var minAltitudeMeters: Double = 1_000 * UnitConversion.metersPerFoot
    public var maxAltitudeMeters: Double = 45_000 * UnitConversion.metersPerFoot
    public var searchRadiusMeters: Double = 25 * UnitConversion.metersPerNauticalMile

    public var altitudeUnit: AltitudeUnit = .feet
    public var speedUnit: SpeedUnit = .knots
    public var distanceUnit: DistanceUnit = .nauticalMiles

    public var automaticTrackingEnabled: Bool = true
    /// Interval between automatic refreshes while the app is active and tracking, seconds.
    public var autoRefreshIntervalSeconds: Int = 300

    /// Daily cap on all AirLabs calls.
    public var dailyRequestLimit: Int = 30
    /// Portion of the daily cap usable by automatic refreshes; the rest is reserved for manual actions.
    public var autoTrackingDailyLimit: Int = 20
    /// Monthly hard cap (kept below the 1,000-call plan to leave a safety margin).
    public var monthlyRequestLimit: Int = 950
    /// Day of month on which the AirLabs allowance resets (1–28).
    public var quotaResetDay: Int = 1

    public var liveActivityEnabled: Bool = true
    public var liveActivityShowsPhoto: Bool = true

    /// Demo data instead of AirLabs. Phase 1 supports demo data only.
    public var useMockData: Bool = true

    public static let planMonthlyAllowance = 1_000
    public static let radiusRangeMeters: ClosedRange<Double> = 1_852...(150 * 1_852)
    public static let altitudeRangeMeters: ClosedRange<Double> = 0...(60_000 * UnitConversion.metersPerFoot)
    public static let refreshIntervalChoices = [120, 300, 600, 900, 1_800]

    public init() {}

    public var filterCriteria: AircraftFilterCriteria {
        AircraftFilterCriteria(minAltitudeMeters: minAltitudeMeters, maxAltitudeMeters: maxAltitudeMeters,
                               radiusMeters: searchRadiusMeters)
    }

    public var formatter: AviationFormatter {
        AviationFormatter(altitudeUnit: altitudeUnit, speedUnit: speedUnit, distanceUnit: distanceUnit)
    }

    /// Returns a copy with every value inside its valid range and internally consistent.
    public func sanitized() -> AppSettings {
        var s = self
        s.minAltitudeMeters = s.minAltitudeMeters.clamped(to: Self.altitudeRangeMeters)
        s.maxAltitudeMeters = s.maxAltitudeMeters.clamped(to: Self.altitudeRangeMeters)
        if s.minAltitudeMeters > s.maxAltitudeMeters { s.maxAltitudeMeters = s.minAltitudeMeters }
        s.searchRadiusMeters = s.searchRadiusMeters.clamped(to: Self.radiusRangeMeters)
        s.autoRefreshIntervalSeconds = max(60, s.autoRefreshIntervalSeconds)
        s.monthlyRequestLimit = s.monthlyRequestLimit.clamped(to: 0...Self.planMonthlyAllowance)
        s.dailyRequestLimit = s.dailyRequestLimit.clamped(to: 0...s.monthlyRequestLimit)
        s.autoTrackingDailyLimit = s.autoTrackingDailyLimit.clamped(to: 0...s.dailyRequestLimit)
        s.quotaResetDay = s.quotaResetDay.clamped(to: 1...28)
        return s
    }

    // Tolerant decoding: keys added in later versions fall back to defaults instead of wiping settings.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        minAltitudeMeters = v(.minAltitudeMeters, d.minAltitudeMeters)
        maxAltitudeMeters = v(.maxAltitudeMeters, d.maxAltitudeMeters)
        searchRadiusMeters = v(.searchRadiusMeters, d.searchRadiusMeters)
        altitudeUnit = v(.altitudeUnit, d.altitudeUnit)
        speedUnit = v(.speedUnit, d.speedUnit)
        distanceUnit = v(.distanceUnit, d.distanceUnit)
        automaticTrackingEnabled = v(.automaticTrackingEnabled, d.automaticTrackingEnabled)
        autoRefreshIntervalSeconds = v(.autoRefreshIntervalSeconds, d.autoRefreshIntervalSeconds)
        dailyRequestLimit = v(.dailyRequestLimit, d.dailyRequestLimit)
        autoTrackingDailyLimit = v(.autoTrackingDailyLimit, d.autoTrackingDailyLimit)
        monthlyRequestLimit = v(.monthlyRequestLimit, d.monthlyRequestLimit)
        quotaResetDay = v(.quotaResetDay, d.quotaResetDay)
        liveActivityEnabled = v(.liveActivityEnabled, d.liveActivityEnabled)
        liveActivityShowsPhoto = v(.liveActivityShowsPhoto, d.liveActivityShowsPhoto)
        useMockData = v(.useMockData, d.useMockData)
    }
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}
