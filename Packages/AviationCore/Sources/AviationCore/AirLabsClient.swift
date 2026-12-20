import Foundation

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPTransport {
    public func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request)
    }
}

/// AirLabs v9 client.
///
/// Guarantees:
/// - every outgoing request is counted by `QuotaManager` **before** it is sent, and refused when over budget;
/// - identical requests in flight are merged, and recent results are served from memory;
/// - HTTPS only; the key never appears in errors (transport errors are rebuilt without their URL);
/// - AirLabs rate-limit errors pause further requests for the documented window.
public actor AirLabsClient {
    public typealias KeyProvider = @Sendable () -> String?

    public static let baseURL = URL(string: "https://airlabs.co/api/v9/")!

    /// Fields requested from `/flights` — only what the app uses.
    public static let flightsFields = [
        "hex", "reg_number", "flag", "lat", "lng", "alt", "dir", "speed", "v_speed", "squawk",
        "flight_number", "flight_icao", "flight_iata", "dep_icao", "dep_iata", "arr_icao", "arr_iata",
        "airline_icao", "airline_iata", "aircraft_icao", "updated", "status",
    ].joined(separator: ",")

    public struct CachePolicy: Sendable {
        public var areaTTL: TimeInterval = 60
        public var queryTTL: TimeInterval = 120
        public var detailTTL: TimeInterval = 600
        public init() {}
    }

    private enum Cached: Sendable {
        case aircraft([Aircraft])
        case detail(FlightDetail?)
    }

    private let transport: HTTPTransport
    private let quota: QuotaManager
    private let keyProvider: KeyProvider
    private let now: @Sendable () -> Date
    private let cachePolicy: CachePolicy
    private var cache: [String: (at: Date, value: Cached)] = [:]
    private var inFlight: [String: Task<Cached, Error>] = [:]
    private var keyRejected = false

    public init(transport: HTTPTransport, quota: QuotaManager, keyProvider: @escaping KeyProvider,
                cachePolicy: CachePolicy = .init(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.quota = quota
        self.keyProvider = keyProvider
        self.cachePolicy = cachePolicy
        self.now = now
    }

    /// Call after the user saves a new key: clears the "rejected" state and any pause it caused.
    public func keyDidChange() async {
        keyRejected = false
        cache.removeAll()
    }

    public func clearCache() { cache.removeAll() }

    // MARK: Public API

    /// Aircraft inside the boxes. One API call per box.
    public func flights(in boxes: [BoundingBox], kind: RequestKind, policy: QuotaPolicy) async throws -> [Aircraft] {
        // Check the whole batch up front so a split box never half-completes.
        if let denial = await quota.check(calls: boxes.count, kind: kind, policy: policy) {
            throw AirLabsError.quotaExhausted(denial)
        }
        var byID: [String: Aircraft] = [:]
        for box in boxes {
            let params = ["bbox": box.apiValue, "_fields": Self.flightsFields]
            let result = try await cached(key: "flights?bbox=\(box.apiValue)", ttl: cachePolicy.areaTTL) {
                .aircraft(try await self.requestAircraft(params: params, kind: kind, policy: policy))
            }
            if case .aircraft(let list) = result { for a in list { byID[a.id] = a } }
        }
        return Array(byID.values)
    }

    /// Aircraft matching an identifier (flight number, registration, hex…). One API call.
    public func flights(matching query: FlightQuery, kind: RequestKind, policy: QuotaPolicy) async throws -> [Aircraft] {
        let p = query.parameter
        let result = try await cached(key: "flights?\(p.name)=\(p.value)", ttl: cachePolicy.queryTTL) {
            .aircraft(try await self.requestAircraft(params: [p.name: p.value, "_fields": Self.flightsFields],
                                                     kind: kind, policy: policy))
        }
        if case .aircraft(let list) = result { return list }
        return []
    }

    /// Detailed information for one flight (closest live/scheduled/landed occurrence). `nil` if AirLabs has none.
    public func flight(_ id: FlightIdentifier, kind: RequestKind, policy: QuotaPolicy) async throws -> FlightDetail? {
        let (name, value) = switch id {
        case .iata(let v): ("flight_iata", v.uppercased())
        case .icao(let v): ("flight_icao", v.uppercased())
        }
        let result = try await cached(key: "flight?\(name)=\(value)", ttl: cachePolicy.detailTTL) {
            let data = try await self.perform(.flight, params: [name: value], kind: kind, policy: policy)
            guard let data else { return .detail(nil) }
            // Normally an object; tolerate an (empty) array for "no flight".
            if let dto: FlightDetailDTO = try? Self.decodeResponse(data) {
                return .detail(dto.toDetail(fetchedAt: self.now()))
            }
            let list: [FlightDetailDTO] = try Self.decodeResponse(data)
            return .detail(list.first?.toDetail(fetchedAt: self.now()))
        }
        if case .detail(let d) = result { return d }
        return nil
    }

    // MARK: Internals

    private func requestAircraft(params: [String: String], kind: RequestKind, policy: QuotaPolicy) async throws -> [Aircraft] {
        guard let data = try await perform(.flights, params: params, kind: kind, policy: policy) else { return [] }
        let list: [LossyElement<FlightDTO>] = try Self.decodeResponse(data)
        return list.compactMap { $0.value?.toAircraft() }
    }

    private func cached(key: String, ttl: TimeInterval, _ load: @escaping @Sendable () async throws -> Cached) async throws -> Cached {
        if let hit = cache[key], now().timeIntervalSince(hit.at) < ttl { return hit.value }
        if let running = inFlight[key] { return try await running.value }
        let task = Task { try await load() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let value = try await task.value
        cache[key] = (now(), value)
        return value
    }

    /// Sends one counted request. Returns `nil` for AirLabs `not_found`.
    private func perform(_ endpoint: AirLabsEndpoint, params: [String: String], kind: RequestKind,
                         policy: QuotaPolicy) async throws -> Data? {
        if keyRejected { throw AirLabsError.keyRejectedEarlier }
        guard let key = keyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw AirLabsError.missingAPIKey
        }

        var components = URLComponents(url: Self.baseURL.appendingPathComponent(endpoint.rawValue), resolvingAgainstBaseURL: false)!
        components.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "api_key", value: key)]
        guard let url = components.url, url.scheme == "https" else {
            throw AirLabsError.invalidResponse("refused non-HTTPS URL")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        try await quota.reserve(endpoint, kind: kind, policy: policy)   // counted from here on, even if it fails

        let data: Data, response: URLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch {
            await quota.recordFailure()
            if error is CancellationError { throw error }
            throw AirLabsError.transport(error)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let apiError = try? JSONDecoder().decode(APIErrorDTO.self, from: data) {
            if apiError.error.code == "not_found" { return nil }
            await quota.recordFailure()
            let mapped = AirLabsError.fromAPI(code: apiError.error.code, message: apiError.error.message?.replacingOccurrences(of: key, with: "•••"))
            await react(to: mapped, policy: policy)
            throw mapped
        }
        guard (200..<300).contains(status) else {
            await quota.recordFailure()
            throw AirLabsError.http(status: status)
        }
        return data
    }

    private func react(to error: AirLabsError, policy: QuotaPolicy) async {
        let t = now()
        switch error {
        case .minuteLimitExceeded: await quota.pause(until: t.addingTimeInterval(65), reason: "AirLabs per-minute limit reached.")
        case .hourLimitExceeded: await quota.pause(until: t.addingTimeInterval(3_600), reason: "AirLabs hourly limit reached.")
        case .monthLimitExceeded:
            await quota.pause(until: await quota.nextReset(policy: policy), reason: "AirLabs monthly allowance used up.")
        case .invalidAPIKey, .expiredAPIKey: keyRejected = true
        default: break
        }
    }

    /// Accepts `{"response": T}` (v9 envelope) or a bare `T`.
    static func decodeResponse<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        do {
            if let env = try? decoder.decode(ResponseEnvelope<T>.self, from: data), let r = env.response { return r }
            return try decoder.decode(T.self, from: data)
        } catch {
            throw AirLabsError.invalidResponse(data.isEmpty ? "empty body" : "unreadable JSON")
        }
    }
}

struct ResponseEnvelope<T: Decodable>: Decodable { var response: T? }

/// Decodes an array element, turning a malformed element into `nil` instead of failing the whole list.
struct LossyElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}
