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
            if oldValue.liveActivityShowsPhoto != settings.liveActivityShowsPhoto, settings.liveActivityShowsPhoto,
               let t = tracking.target?.aircraft { loadPhoto(for: t) }
            if oldValue.liveActivityEnabled != settings.liveActivityEnabled || oldValue.liveActivityShowsPhoto != settings.liveActivityShowsPhoto || oldValue.altitudeUnit != settings.altitudeUnit
                || oldValue.speedUnit != settings.speedUnit { syncLiveActivity() }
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
    private(set) var flightDetails: [String: FlightDetail] = [:] {
        didSet {
            if let t = tracking.target?.aircraft { loadPhoto(for: t) }
            syncLiveActivity()
        }
    }

    // MARK: Tracking
    var selectedAircraftID: String?
    private(set) var tracking = TrackingEngine() {
        didSet {
            if tracking.snapshot != oldValue.snapshot { TrackingStore.save(tracking.snapshot) }
            if let t = tracking.target?.aircraft, t.id != oldValue.target?.aircraft.id, detail(for: t) == nil {
                // One details call per new target (model name, arrival time for the Live Activity).
                // Automatic targets use the automatic budget; demo data costs nothing.
                let kind: RequestKind = tracking.mode == .manual ? .manual : .automatic
                if settings.liveActivityEnabled || tracking.mode == .manual { Task { await loadDetail(for: t, kind: kind) } }
            }
            if let t = tracking.target?.aircraft, t.id != oldValue.target?.aircraft.id { loadPhoto(for: t) }
            syncLiveActivity()
        }
    }
    let liveActivities = LiveActivityController()
    let photoService = AircraftPhotoService()
    /// Photo lookups by normalised registration.
    private(set) var photos: [String: PhotoState] = [:] {
        didSet { syncLiveActivity() }
    }
    private(set) var liveActivityError: String?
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
        tracking = TrackingEngine(restoring: TrackingStore.load(), automaticEnabled: settings.automaticTrackingEnabled, now: .now)
        if tracking.mode == .manual { lastManualFetch = tracking.target?.lastSeenAt }
        Task { await refreshQuotaStatus() }
        syncLiveActivity()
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
        trackingEvaluated = true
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
        if let t = tracking.target?.aircraft {
            // The tracked flight's own query is the newest information about it.
            if let existing = byID[t.id], (existing.updated ?? .distantPast) > (t.updated ?? .distantPast) {} else { byID[t.id] = t }
        }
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
    /// Time of the last successful targeted query for the manual target.
    private(set) var lastManualFetch: Date?
    /// Loss episodes for which a flight-details check has already been made (avoids repeat calls).
    private var landingCheckDone: String?

    func trackManually(_ aircraft: Aircraft) {
        tracking.trackManually(aircraft, now: .now)
        lastManualFetch = .now          // the aircraft data we just selected is current
        landingCheckDone = nil
        // Free: if the area data contains it, refresh from that.
        applyRankingToTracking()
    }

    func stopTracking() {
        trackingEvaluated = true
        tracking.stop(automaticEnabled: settings.automaticTrackingEnabled, now: .now)
        lastManualFetch = nil
        applyRankingToTracking()
    }

    /// Feeds the latest successful nearby result to the tracker.
    private func applyRankingToTracking() {
        guard let nearby, location.coordinate != nil else { return }
        trackingEvaluated = true
        tracking.update(with: rankedNearby, criteria: settings.filterCriteria, now: nearby.fetchedAt)
        if tracking.mode == .automatic {
            consecutiveEmptyRefreshes = tracking.target == nil ? consecutiveEmptyRefreshes + 1 : 0
        }
    }

    /// Refreshes the manual target with its own query (1 call): works wherever the flight is, not just nearby.
    func refreshManualTarget(_ kind: RequestKind) async {
        guard tracking.mode == .manual, let target = tracking.target, target.isActive else { return }
        let a = target.aircraft
        if isDemoData {
            // Demo: the target is found in the regenerated demo traffic (by id).
            let demo = try? await dataSource.fetchAircraft(in: BoundingBox.boxes(around: a.coordinate, radiusMeters: 150_000), kind: kind, policy: quotaPolicy)
            tracking.updateManualTarget(found: demo?.first { $0.id == a.id }, now: .now)
            lastManualFetch = .now
            return
        }
        let query: FlightQuery
        if let hex = a.hex { query = .hex(hex) }
        else if let icao = a.flightICAO { query = .flightICAO(icao) }
        else if let iata = a.flightIATA { query = .flightIATA(iata) }
        else if let reg = a.registration { query = .registration(reg) }
        else { nearbyError = "The tracked aircraft has no identifier that AirLabs can search for."; return }
        do {
            let results = try await airLabsSource.client.flights(matching: query, kind: kind, policy: quotaPolicy)
            let match = results.first { r in
                if let h = a.hex, let rh = r.hex { return h.lowercased() == rh.lowercased() }
                return true
            }
            tracking.updateManualTarget(found: match, now: .now)
            lastManualFetch = .now
            if let match { trails.ingest([match], at: .now) }
            await checkLandingIfNeeded()
        } catch {
            // Not fed to the tracker: an error is not evidence that the flight vanished.
            nearbyError = error.localizedDescription
        }
        await refreshQuotaStatus()
    }

    /// After the manual target has been missing twice, ask AirLabs once whether the flight landed.
    private func checkLandingIfNeeded() async {
        guard let t = tracking.target, t.isActive, t.missedRefreshes >= 2,
              let (key, id) = Self.flightIdentifier(for: t.aircraft) else { return }
        let episode = "\(key)@\(t.lastSeenAt.timeIntervalSince1970)"
        guard landingCheckDone != episode else { return }
        landingCheckDone = episode
        guard await quota.check(kind: .automatic, policy: quotaPolicy) == nil else { return }
        do {
            if let d = try await airLabsSource.client.flight(id, kind: .automatic, policy: quotaPolicy) {
                flightDetails[key] = d
                if d.flightStatus == .landed {
                    tracking.endManual(.landed(arrival: d.arrival.actual ?? d.arrival.estimated), now: .now)
                }
            }
        } catch {
            detailErrors[key] = error.localizedDescription
        }
    }

    // MARK: Photos

    /// Registration from the flight details if loaded, otherwise from the position data.
    func registration(for aircraft: Aircraft) -> String? {
        detail(for: aircraft)?.registration ?? aircraft.registration
    }

    /// Model name from AirLabs' flight details, else decoded from the ICAO type code.
    func modelName(for aircraft: Aircraft) -> String? {
        detail(for: aircraft)?.model ?? AircraftTypeDirectory.name(icao: aircraft.aircraftICAO ?? detail(for: aircraft)?.aircraftICAO)
    }

    /// What a photo lookup may use. Demo registrations are invented, so demo aircraft only get type photos.
    private func photoQuery(for aircraft: Aircraft) -> (registration: String?, model: String?) {
        (isDemoData ? nil : registration(for: aircraft), modelName(for: aircraft))
    }

    /// Why no photo is looked up for this aircraft, or nil if a lookup is allowed.
    func photoUnavailableReason(for aircraft: Aircraft) -> String? {
        if !settings.liveActivityShowsPhoto { return "Aircraft photos are turned off in Settings." }
        let q = photoQuery(for: aircraft)
        if q.registration == nil && q.model == nil {
            return isDemoData ? "Demo aircraft of an unknown type have no photo."
                              : "Registration and type unavailable, so no photo can be matched."
        }
        return nil
    }

    private func photoKey(for aircraft: Aircraft) -> String {
        let q = photoQuery(for: aircraft)
        return "\(q.registration.map(PhotoFileStore.key(for:)) ?? "-")|\(q.model.map(PhotoFileStore.typeKey(for:)) ?? "-")"
    }

    func photoState(for aircraft: Aircraft) -> PhotoState? { photos[photoKey(for: aircraft)] }
    @ObservationIgnored private var photoFailedAt: [String: Date] = [:]

    /// Looks up a photo once per aircraft identity (results are also cached on disk). Free: no AirLabs calls.
    func loadPhoto(for aircraft: Aircraft, retry: Bool = false) {
        guard photoUnavailableReason(for: aircraft) == nil else { return }
        let q = photoQuery(for: aircraft)
        let key = photoKey(for: aircraft)
        switch photos[key] {
        case .loading?, .found?, PhotoState.none?: return
        case .failed? where !retry:
            // Failures are retried automatically, at most every 5 minutes.
            if let at = photoFailedAt[key], Date.now.timeIntervalSince(at) < 300 { return }
        default: break
        }
        photos[key] = .loading
        Task {
            let result = await photoService.photo(registration: q.registration, model: q.model)
            if case .failed = result { photoFailedAt[key] = .now } else { photoFailedAt[key] = nil }
            photos[key] = result
        }
    }

    func clearPhotoCache() async {
        await photoService.clearCache()
        photos = [:]
    }

    // MARK: Live Activity

    private var liveActivityTask: Task<Void, Never>?
    /// False until automatic tracking has evaluated fresh data after launch. Automatic targets are not restored,
    /// so without this the activity left from the last session would be ended and restarted on every launch.
    private var trackingEvaluated = false

    /// Current Live Activity content, built only from known data.
    var liveActivityState: FlightActivityState? {
        guard let t = tracking.target else { return nil }
        var photoKey: String?, photo: AircraftPhoto?
        if settings.liveActivityShowsPhoto, case .found(let p, let key)? = photoState(for: t.aircraft) {
            photoKey = key; photo = p
        }
        return FlightActivityState.make(target: t, detail: detail(for: t.aircraft), isManual: tracking.mode == .manual,
                                        isDemo: isDemoData, altitudeUnit: settings.altitudeUnit, speedUnit: settings.speedUnit,
                                        photoKey: photoKey, photo: photo)
    }

    /// Serialised so updates arrive in order.
    private func syncLiveActivity() {
        if tracking.target == nil, tracking.mode == .automatic, !trackingEvaluated, settings.liveActivityEnabled { return }
        let targetID = tracking.target?.aircraft.id
        let state = liveActivityState
        let enabled = settings.liveActivityEnabled
        // Content goes stale after two missed refresh intervals.
        let staleAfter = TimeInterval(settings.autoRefreshIntervalSeconds) * 2 + 60
        let previous = liveActivityTask
        liveActivityTask = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await self.liveActivities.sync(targetID: targetID, state: state, enabled: enabled, staleAfter: staleAfter)
            self.liveActivityError = self.liveActivities.lastError
        }
    }

    /// Whether timed refreshes are useful right now.
    private var pollingWanted: Bool {
        switch tracking.mode {
        case .off: false
        case .automatic: true
        case .manual: tracking.target?.isActive == true
        }
    }

    /// Timed refresh loop. Runs only while the app is active (the caller cancels it in the background).
    /// Requests stay within the automatic budget; when it is used up the loop waits and explains why.
    /// Automatic mode refreshes the area around you; manual mode refreshes only the tracked flight.
    func runTrackingLoop() async {
        defer { nextPollAt = nil }
        while !Task.isCancelled {
            guard pollingWanted else {
                pollingPausedReason = nil
                nextPollAt = nil
                if (try? await Task.sleep(for: .seconds(5))) == nil { return }
                continue
            }
            let manual = tracking.mode == .manual
            if !manual, location.coordinate == nil {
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
                                              consecutiveEmptyRefreshes: manual ? 0 : consecutiveEmptyRefreshes,
                                              lastFetch: manual ? lastManualFetch : nearby?.fetchedAt, now: .now)
            nextPollAt = Date.now.addingTimeInterval(delay)
            // Sleep in short steps so settings changes (interval, mode) take effect promptly.
            if delay > 0 {
                if (try? await Task.sleep(for: .seconds(min(delay, 15)))) == nil { return }
                continue
            }
            if manual {
                await refreshManualTarget(.automatic)
            } else if !isRefreshingNearby {
                await refreshNearby(.automatic, force: true)
            }
            // Always yield between iterations. Without this, an early return (e.g. another refresh already
            // running) would spin this loop on the main actor and freeze the UI.
            if (try? await Task.sleep(for: .seconds(1))) == nil { return }
        }
    }
}

enum TrackingStore {
    private static let key = "tracking.v1"
    static func load() -> TrackingSnapshot? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(TrackingSnapshot.self, from: $0) }
    }
    static func save(_ s: TrackingSnapshot) {
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: key) }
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
