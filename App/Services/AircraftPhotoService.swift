import Foundation
import AviationCore

enum PhotoState: Equatable {
    case loading
    case found(AircraftPhoto, key: String)
    case none
    case failed(String)
}

/// Finds, downloads and caches airframe photos.
/// - Lookups (including "no photo") are cached on disk: 30 days when found, 7 days when not.
/// - Images are downscaled to at most 480 px and kept in the App Group container (at most 60 files).
/// - Only the registration is sent to the photo source; images are fetched only from https Wikimedia hosts.
actor AircraftPhotoService {
    private let provider: AircraftPhotoProvider
    private let transport: HTTPTransport
    private let lookups: PhotoLookupCache
    private let files: PhotoFileStore?
    private var inFlight: [String: Task<PhotoState, Never>] = [:]

    var sourceName: String { provider.name }

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: config)
        transport = session
        provider = WikimediaCommonsPhotoProvider(transport: session)
        files = PhotoStorage.fileStore
        let cacheDir = PhotoStorage.sharedDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("AircraftPhotos")
        lookups = PhotoLookupCache(fileURL: cacheDir.appendingPathComponent("lookups.json"))
    }

    var isStorageAvailable: Bool { files != nil }

    /// Exact registration first (when given); otherwise or failing that, a photo of the same model, disclosed as such.
    func photo(registration: String?, model: String?) async -> PhotoState {
        var failure: PhotoState?
        if let registration, PhotoFileStore.key(for: registration).count >= 3 {
            let r = await merged(PhotoFileStore.key(for: registration)) { await self.resolve(key: $0) { try await self.provider.photo(registration: registration) } }
            if case .found = r { return r }
            if case .failed = r { failure = r }
        }
        if let model {
            let r = await merged(PhotoFileStore.typeKey(for: model)) { await self.resolve(key: $0) { try await self.provider.photo(model: model) } }
            if case .found = r { return r }
            if case .failed = r { failure = failure ?? r }
        }
        return failure ?? .none
    }

    /// Identical lookups in flight share one task.
    private func merged(_ key: String, _ work: @escaping @Sendable (String) async -> PhotoState) async -> PhotoState {
        if let running = inFlight[key] { return await running.value }
        let task = Task { await work(key) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    private func resolve(key: String, lookup: @Sendable () async throws -> AircraftPhoto?) async -> PhotoState {
        guard let files else { return .failed("Photo storage is unavailable (App Group not enabled).") }
        switch await lookups.entry(for: key) {
        case PhotoLookupCache.Entry.none?:
            return .none
        case .found(let photo)?:
            if files.hasImage(for: key) { files.touch(key); return .found(photo, key: key) }
            return await download(photo, key: key, files: files)
        case nil:
            do {
                guard let photo = try await lookup() else {
                    await lookups.store(.none, for: key)
                    return .none
                }
                await lookups.store(.found(photo), for: key)
                return await download(photo, key: key, files: files)
            } catch PhotoProviderError.service {
                // Not cached: retried later.
                return .failed("Wikimedia Commons is busy right now. The photo will be looked up again shortly.")
            } catch {
                // Not cached: a network failure is retried next time.
                return .failed("Photo lookup failed. Check your connection.")
            }
        }
    }

    private func download(_ photo: AircraftPhoto, key: String, files: PhotoFileStore) async -> PhotoState {
        guard photo.imageURL.scheme == "https", let host = photo.imageURL.host, host.hasSuffix(".wikimedia.org") else {
            return .failed("Photo host not allowed.")
        }
        var request = URLRequest(url: photo.imageURL, timeoutInterval: 30)
        request.setValue("AviationLive/0.1 (private personal iOS app)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await transport.send(request)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
                  data.count < 8_000_000, files.store(data, for: key) else {
                return .failed("The photo could not be downloaded.")
            }
            return .found(photo, key: key)
        } catch {
            return .failed("The photo could not be downloaded.")
        }
    }

    func clearCache() async {
        inFlight.values.forEach { $0.cancel() }
        inFlight = [:]
        await lookups.removeAll()
        files?.removeAll()
    }

    func cacheBytes() -> Int { files?.totalBytes() ?? 0 }
}
