import Foundation
import AviationCore
import Observation

/// Result of one area request: what was asked for, what came back, and when.
struct AreaSnapshot: Sendable {
    var boxes: [BoundingBox]
    var center: Coordinate
    var aircraft: [Aircraft]
    var fetchedAt: Date
}

@MainActor
@Observable
final class AppModel {
    // MARK: Settings
    var settings: AppSettings {
        didSet {
            let clean = settings.sanitized()
            if clean != settings { settings = clean; return }
            SettingsStore.save(settings)
            if oldValue.useMockData != settings.useMockData { dataSourceChanged() }
            if oldValue.automaticTrackingEnabled != settings.automaticTrackingEnabled {
                tracking.setAutomaticEnabled(settings.automaticTrackingEnabled, now: .now)
                if settings.automaticTrackingEnabled { applyRankingToTracking() }
            }
            if oldValue.quotaResetDay != settings.quotaResetDay || oldValue.dailyRequestLimit != settings.dailyRequestLimit
                || oldValue.monthlyRequestLimit != settings.monthlyRequestLimit || oldValue.autoTrackingDailyLimit != settings.autoTrackingDailyLimit {
                Task { await refreshQuotaStatus() }
            }
        }
    }

    var quotaPolicy: QuotaPolicy { QuotaPolicy(settings) }

    // MARK: Services
    let location = LocationService()
    let quota: QuotaManager
    let client: AirLabsClient
    private let demoSource = DemoAircraftDataSource()
    private let airLabsSource: AirLabsAircraftDataSource

    private(set) var hasAPIKey: Bool
    private(set) var quotaStatus: QuotaStatus?

    /// Real data requires a saved key and the demo switch turned off.
    var isDemoData: Bool { settings.useMockData || !hasAPIKey }
    var dataSource: any AircraftDataSource { isDemoData ? demoSource : airLabsSource }

    // MARK: Data
    private(set) var nearby: AreaSnapshot?
    private(set) var explore: AreaSnapshot?
    private(set) var trails = TrailAccumulator()
    private(set) var isRefreshingNearby = false
    private(set) var isRefreshingExplore = false
    private(set) var nearbyError: String?
    private(set) var exploreError: String?
    /// Flight details by flight identifier (IATA or ICAO), cached for the session.
    private(set) var flightDetails: [String: FlightDetail] = [:]

    // MARK: Tracking
    var selectedAircraftID: String?
    private(set) var tracking = TrackingEngine()
    /// Why automatic polling is currently not running (nil while polling normally).
    private(set) var pollingPausedReason: String?
    /// When the polling loop plans its next refresh.
    private(set) var nextPollAt: Date?
    private var consecutiveEmptyRefreshes = 0

    /// Explore requests larger than this (degrees of latitude) are refused to avoid huge responses.
    static let maxExploreLatitudeSpan = 6.0

    init() {
        settings = SettingsStore.load()
        hasAPIKey = KeychainStore.readAPIKey() != nil

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AviationLive", isDirectory: true)
        quota = QuotaManager(storage: FileQuotaStorage(url: support.appendingPathComponent("quota.json")))

        // Ephemeral session with no URL cache: request URLs contain the key and must never be written to disk.
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20
        client = AirLabsClient(transport: URLSession(configuration: config), quota: quota,
                               keyProvider: { KeychainStore.readAPIKey() })
        airLabsSource = AirLabsAircraftDataSource(client: client)
        tracking.setAutomaticEnabled(settings.automaticTrackingEnabled, now: .now)
        Task { await refreshQuotaStatus() }
    }

    // MARK: API key

    func saveAPIKey(_ raw: String) async throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        try KeychainStore.saveAPIKey(key)
        hasAPIKey = true
        await client.keyDidChange()
        await quota.clearPause()
        await refreshQuotaStatus()
    }

    func deleteAPIKey() async throws {
        try KeychainStore.deleteAPIKey()
        hasAPIKey = false
        await client.keyDidChange()
        dataSourceChanged()
    }

    func refreshQuotaStatus() async {
        quotaStatus = await quota.status(policy: quotaPolicy)
    }

    func setExternalUsage(_ calls: Int) async {
        await quota.setExternalUsage(calls, policy: quotaPolicy)
        await refreshQuotaStatus()
    }

    private func dataSourceChanged() {
        tracking.stop(automaticEnabled: settings.automaticTrackingEnabled, now: .now)
        nearby = nil
        explore = nil
        trails = TrailAccumulator()
        nearbyError = nil
        exploreError = nil
    }

    // MARK: Derived

    var allAircraft: [Aircraft] {
        var byID: [String: Aircraft] = [:]
        let snapshots = [nearby, explore].compactMap { $0 }.sorted { $0.fetchedAt < $1.fetchedAt }
        for s in snapshots { for a in s.aircraft { byID[a.id] = a } }
        for a in searchResults { if byID[a.id] == nil { byID[a.id] = a } }
        return Array(byID.values)
    }

    func aircraft(id: String?) -> Aircraft? {
        guard let id else { return nil }
        return allAircraft.first { $0.id == id }
    }

    var rankedNearby: [RankedAircraft] {
        guard let origin = location.coordinate, let nearby else { return [] }
        return AircraftRanking.rank(nearby.aircraft, from: origin, criteria: settings.filterCriteria)
    }

    func ranked(_ aircraft: Aircraft) -> RankedAircraft? {
        guard let origin = location.coordinate else { return nil }
        return AircraftRanking.rank([aircraft], from: origin, criteria: settings.filterCriteria).first
    }

    func trail(for id: String) -> [Coordinate] { trails.coordinates(for: id) }

    // MARK: Refresh

    /// Refreshes the area around the user.
    /// - `.automatic` triggers (first fix, movement) are skipped while the last result is still fresh;
    /// - `.manual` (button, pull-to-refresh) always runs, subject to the quota.
    func refreshNearby(_ kind: RequestKind, force: Bool = false) async {
        guard !isRefreshingNearby, let origin = location.coordinate else { return }
        if kind == .automatic, !force, !isDemoData,
           !RefreshPolicy.shouldAutoRefresh(lastFetch: nearby?.fetchedAt, lastCenter: nearby?.center, now: .now, center: origin,
                                            interval: TimeInterval(settings.autoRefreshIntervalSeconds),
                                            radiusMeters: settings.searchRadiusMeters) {
            return
        }
        isRefreshingNearby = true
        defer { isRefreshingNearby = false }
        await demoSource.setAnchor(origin)
        let boxes = BoundingBox.boxes(around: origin, radiusMeters: settings.searchRadiusMeters)
        do {
            let result = try await dataSource.fetchAircraft(in: boxes, kind: kind, policy: quotaPolicy)
            nearby = AreaSnapshot(boxes: boxes, center: origin, aircraft: result, fetchedAt: .now)
            nearbyError = nil
            await ingestTrails(result, near: origin)
            applyRankingToTracking()
        } catch is CancellationError {
        } catch {
            // Failed refreshes are not fed to the tracker: missing data must not look like a vanished aircraft.
            nearbyError = error.localizedDescription
        }
        await refreshQuotaStatus()
    }

    enum ExploreRefreshOutcome: Equatable { case refreshed, zoomInRequired, failed }

    @discardableResult
    func refreshExplore(center: Coordinate, latitudeDelta: Double, longitudeDelta: Double, kind: RequestKind) async -> ExploreRefreshOutcome {
        guard latitudeDelta <= Self.maxExploreLatitudeSpan else { return .zoomInRequired }
        guard !isRefreshingExplore else { return .refreshed }
        isRefreshingExplore = true
        defer { isRefreshingExplore = false }
        if let origin = location.coordinate { await demoSource.setAnchor(origin) }
        let boxes = BoundingBox.boxes(center: center, latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
        defer { Task { await refreshQuotaStatus() } }
        do {
            let result = try await dataSource.fetchAircraft(in: boxes, kind: kind, policy: quotaPolicy)
            explore = AreaSnapshot(boxes: boxes, center: center, aircraft: result, fetchedAt: .now)
            exploreError = nil
            await ingestTrails(result, near: center)
            return .refreshed
        } catch is CancellationError {
            return .failed
        } catch {
            exploreError = error.localizedDescription
            return .failed
        }
    }

    private func ingestTrails(_ aircraft: [Aircraft], near center: Coordinate) async {
        if isDemoData {
            let seeded = await demoSource.trails(near: center)
            for (id, pts) in seeded { trails.seed(id, pts, endingAt: .now, interval: 20) }
        } else {
            trails.ingest(aircraft, at: .now)
        }
    }

    // MARK: Online search (1 API call per search, manual)

    private(set) var searchResults: [Aircraft] = []
    private(set) var searchError: String?
    private(set) var isSearching = false
    private(set) var lastSearch: FlightQuery?

    func searchOnline(_ query: FlightQuery) async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false }
        lastSearch = query
        do {
            searchResults = try await dataSource.search(query, policy: quotaPolicy)
            searchError = nil
        } catch {
            searchResults = []
            searchError = error.localizedDescription
        }
        await refreshQuotaStatus()
    }

    // MARK: Flight details (1 API call, manual, cached)

    private(set) var detailErrors: [String: String] = [:]
    private(set) var loadingDetails: Set<String> = []

    static func flightIdentifier(for a: Aircraft) -> (key: String, id: FlightIdentifier)? {
        if let iata = a.flightIATA { return ("iata:\(iata.uppercased())", .iata(iata)) }
        if let icao = a.flightICAO { return ("icao:\(icao.uppercased())", .icao(icao)) }
        return nil
    }

    func detail(for a: Aircraft) -> FlightDetail? {
        guard let key = Self.flightIdentifier(for: a)?.key, let d = flightDetails[key] else { return nil }
        // Guard against AirLabs returning a different airframe for a reused flight number.
        if let hex = a.hex, let dHex = d.hex, hex.lowercased() != dHex.lowercased() { return nil }
        return d
    }

    func loadDetail(for a: Aircraft, kind: RequestKind = .manual) async {
        guard let (key, id) = Self.flightIdentifier(for: a), !loadingDetails.contains(key) else { return }
        loadingDetails.insert(key)
        defer { loadingDetails.remove(key) }
        do {
            if let d = try await dataSource.flightDetail(id, kind: kind, policy: quotaPolicy) {
                flightDetails[key] = d
                detailErrors[key] = nil
            } else {
                detailErrors[key] = "AirLabs has no details for this flight."
            }
        } catch {
            detailErrors[key] = error.localizedDescription
        }
        await refreshQuotaStatus()
    }

    // MARK: Tracking

    var trackedAircraftID: String? { tracking.target?.aircraft.id }
    /// Latest known state of the tracked aircraft (may be old when the signal is lost).
    var trackedAircraft: Aircraft? { tracking.target?.aircraft }

    func trackManually(_ aircraft: Aircraft) {
        tracking.trackManually(aircraft, now: .now)
        applyRankingToTracking(manualOnlyIfPresent: true)
    }

    func stopTracking() {
        tracking.stop(automaticEnabled: settings.automaticTrackingEnabled, now: .now)
        applyRankingToTracking()
    }

    /// Feeds the latest successful nearby result to the tracker.
    private func applyRankingToTracking(manualOnlyIfPresent: Bool = false) {
        guard let nearby, location.coordinate != nil else { return }
        let ranked = rankedNearby
        if manualOnlyIfPresent, let id = trackedAircraftID, !ranked.contains(where: { $0.id == id }) { return }
        tracking.update(with: ranked, criteria: settings.filterCriteria, now: nearby.fetchedAt)
        if tracking.mode == .automatic {
            consecutiveEmptyRefreshes = tracking.target == nil ? consecutiveEmptyRefreshes + 1 : 0
        }
    }

    /// Whether timed refreshes are useful right now.
    private var pollingWanted: Bool {
        switch tracking.mode {
        case .off: false
        case .automatic: true
        case .manual: tracking.target != nil
        }
    }

    /// Timed refresh loop. Runs only while the app is active (the caller cancels it in the background).
    /// Requests stay within the automatic budget; when it is used up the loop waits and explains why.
    func runTrackingLoop() async {
        defer { nextPollAt = nil }
        while !Task.isCancelled {
            guard pollingWanted else {
                pollingPausedReason = nil
                nextPollAt = nil
                if (try? await Task.sleep(for: .seconds(5))) == nil { return }
                continue
            }
            guard location.coordinate != nil else {
                pollingPausedReason = "Waiting for your location."
                if (try? await Task.sleep(for: .seconds(5))) == nil { return }
                continue
            }
            if !isDemoData, let denial = await quota.check(kind: .automatic, policy: quotaPolicy) {
                pollingPausedReason = denial.message
                nextPollAt = nil
                if (try? await Task.sleep(for: .seconds(60))) == nil { return }
                continue
            }
            pollingPausedReason = nil
            let delay = PollingSchedule.delay(baseInterval: TimeInterval(settings.autoRefreshIntervalSeconds),
                                              consecutiveEmptyRefreshes: tracking.mode == .automatic ? consecutiveEmptyRefreshes : 0,
                                              lastFetch: nearby?.fetchedAt, now: .now)
            nextPollAt = Date.now.addingTimeInterval(delay)
            // Sleep in short steps so settings changes (interval, mode) take effect promptly.
            if delay > 0 {
                if (try? await Task.sleep(for: .seconds(min(delay, 15)))) == nil { return }
                continue
            }
            if !isRefreshingNearby {
                await refreshNearby(.automatic, force: true)
            }
            // Always yield between iterations. Without this, an early return from refreshNearby
            // (e.g. another refresh already running) would spin this loop on the main actor and freeze the UI.
            if (try? await Task.sleep(for: .seconds(1))) == nil { return }
        }
    }
}

enum SettingsStore {
    private static let key = "settings.v1"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s.sanitized()
    }

    static func save(_ s: AppSettings) {
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: key) }
    }
}
