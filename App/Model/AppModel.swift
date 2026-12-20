import Foundation
import AviationCore
import Observation

enum TrackingMode: String, Codable, Sendable {
    case none, automatic, manual
}

/// Result of one area request: what was asked for, what came back, and when.
struct AreaSnapshot: Sendable {
    var boxes: [BoundingBox]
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
        }
    }

    // MARK: Services
    let location = LocationService()
    private let demoSource = DemoAircraftDataSource()
    var dataSource: any AircraftDataSource { demoSource }

    // MARK: Data
    private(set) var nearby: AreaSnapshot?
    private(set) var explore: AreaSnapshot?
    private(set) var trails: [String: [Coordinate]] = [:]
    private(set) var isRefreshingNearby = false
    private(set) var isRefreshingExplore = false
    private(set) var nearbyError: String?
    private(set) var exploreError: String?

    // MARK: Selection and tracking (full logic arrives in Phases 3–4)
    var selectedAircraftID: String?
    private(set) var trackingMode: TrackingMode = .none
    private(set) var trackedAircraftID: String?

    /// Explore requests larger than this (degrees of latitude) are refused to avoid huge responses.
    static let maxExploreLatitudeSpan = 6.0

    init() {
        settings = SettingsStore.load()
    }

    // MARK: Derived

    /// Every aircraft currently known, de-duplicated by id (newest fetch wins).
    var allAircraft: [Aircraft] {
        var byID: [String: Aircraft] = [:]
        let snapshots = [nearby, explore].compactMap { $0 }.sorted { $0.fetchedAt < $1.fetchedAt }
        for s in snapshots { for a in s.aircraft { byID[a.id] = a } }
        return Array(byID.values)
    }

    func aircraft(id: String?) -> Aircraft? {
        guard let id else { return nil }
        return allAircraft.first { $0.id == id }
    }

    /// Nearby aircraft ranked by distance from the user. Empty without a location fix.
    var rankedNearby: [RankedAircraft] {
        guard let origin = location.coordinate, let nearby else { return [] }
        return AircraftRanking.rank(nearby.aircraft, from: origin, criteria: settings.filterCriteria)
    }

    func ranked(_ aircraft: Aircraft) -> RankedAircraft? {
        guard let origin = location.coordinate else { return nil }
        return AircraftRanking.rank([aircraft], from: origin, criteria: settings.filterCriteria).first
    }

    var isDemoData: Bool { dataSource.kind == .demo }

    // MARK: Refresh

    /// Refreshes the area around the user. Callers trigger this explicitly (appear, manual refresh, real movement);
    /// it is never called from a view body.
    func refreshNearby() async {
        guard !isRefreshingNearby, let origin = location.coordinate else { return }
        isRefreshingNearby = true
        defer { isRefreshingNearby = false }
        await demoSource.setAnchor(origin)
        let boxes = BoundingBox.boxes(around: origin, radiusMeters: settings.searchRadiusMeters)
        do {
            let result = try await dataSource.fetchAircraft(in: boxes)
            nearby = AreaSnapshot(boxes: boxes, aircraft: result, fetchedAt: .now)
            nearbyError = nil
            await mergeTrails(boxes: boxes)
        } catch is CancellationError {
            // View went away; keep previous data.
        } catch {
            nearbyError = error.localizedDescription
        }
    }

    enum ExploreRefreshOutcome: Equatable { case refreshed, zoomInRequired, failed }

    @discardableResult
    func refreshExplore(center: Coordinate, latitudeDelta: Double, longitudeDelta: Double) async -> ExploreRefreshOutcome {
        guard latitudeDelta <= Self.maxExploreLatitudeSpan else { return .zoomInRequired }
        guard !isRefreshingExplore else { return .refreshed }
        isRefreshingExplore = true
        defer { isRefreshingExplore = false }
        if let origin = location.coordinate { await demoSource.setAnchor(origin) }
        let boxes = BoundingBox.boxes(center: center, latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
        do {
            let result = try await dataSource.fetchAircraft(in: boxes)
            explore = AreaSnapshot(boxes: boxes, aircraft: result, fetchedAt: .now)
            exploreError = nil
            await mergeTrails(boxes: boxes)
            return .refreshed
        } catch is CancellationError {
            return .failed
        } catch {
            exploreError = error.localizedDescription
            return .failed
        }
    }

    private func mergeTrails(boxes: [BoundingBox]) async {
        let new = await dataSource.trails(in: boxes)
        trails.merge(new) { _, newer in newer }
    }

    // MARK: Tracking (placeholder until Phase 3/4)

    func trackManually(_ aircraft: Aircraft) {
        trackingMode = .manual
        trackedAircraftID = aircraft.id
    }

    func stopTracking() {
        trackingMode = settings.automaticTrackingEnabled ? .automatic : .none
        trackedAircraftID = nil
    }

    var trackedAircraft: Aircraft? { aircraft(id: trackedAircraftID) }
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
