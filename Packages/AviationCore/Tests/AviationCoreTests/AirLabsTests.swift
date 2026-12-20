import Foundation
import Testing
@testable import AviationCore

// MARK: - Test doubles

/// Scripted transport: returns queued responses and records every request it receives.
final class MockTransport: HTTPTransport, @unchecked Sendable {
    enum Reply { case json(String, status: Int = 200), failure(URLError), delayed(String, ms: Int) }
    private let lock = NSLock()
    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    var count: Int { lock.withLock { requests.count } }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let reply: Reply = lock.withLock {
            requests.append(request)
            return replies.isEmpty ? .json(#"{"response":[]}"#) : replies.removeFirst()
        }
        switch reply {
        case .json(let body, let status):
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        case .failure(let e):
            throw e
        case .delayed(let body, let ms):
            try await Task.sleep(for: .milliseconds(ms))
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
}

final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var t: Date
    init(_ t: Date) { self.t = t }
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t = t.addingTimeInterval(s) } }
}

let testKey = "TEST-KEY-1234567890"
let utcCalendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
let policy = QuotaPolicy(monthlyLimit: 950, dailyLimit: 30, automaticDailyLimit: 20, resetDay: 1)
let helBox = BoundingBox(south: 59.9, west: 24.3, north: 60.6, east: 25.6)

func makeClient(_ transport: MockTransport, clock: Clock = Clock(Date(timeIntervalSince1970: 1_798_000_000)),
                key: String? = testKey, storage: InMemoryQuotaStorage = .init()) -> (AirLabsClient, QuotaManager) {
    let quota = QuotaManager(storage: storage, calendar: utcCalendar, now: { clock.now })
    let client = AirLabsClient(transport: transport, quota: quota, keyProvider: { key }, now: { clock.now })
    return (client, quota)
}

// MARK: - Fixtures (shape per airlabs.co/docs; values illustrative)

enum Fixture {
    static let flights = """
    {"request":{"lang":"en","currency":"USD"},
     "response":[
      {"hex":"461F2A","reg_number":"OH-LZA","flag":"FI","lat":60.31,"lng":24.96,"alt":7078,"dir":245,"speed":775,"v_speed":-7.8,
       "squawk":"2311","flight_number":"1","flight_icao":"FIN1","flight_iata":"AY1","dep_icao":"EFHK","dep_iata":"HEL",
       "arr_icao":"KJFK","arr_iata":"JFK","airline_icao":"FIN","airline_iata":"AY","aircraft_icao":"A359","updated":1798000000,"status":"en-route"},
      {"hex":"4CA123","lat":"60.20","lng":"24.70","alt":"3500","dir":"90","speed":"400","updated":"1797999900"},
      {"hex":"NOPOS","alt":1000},
      {"hex":"BADLAT","lat":123.0,"lng":24.0},
      "garbage"
     ]}
    """

    static let flightDetail = """
    {"response":{"hex":"461F2A","reg_number":"OH-LZA","aircraft_icao":"A359","lat":60.31,"lng":24.96,"alt":10668,"dir":245,"speed":926,
     "flight_iata":"AY1","flight_icao":"FIN1","flight_number":"1","airline_iata":"AY","airline_icao":"FIN",
     "dep_iata":"HEL","dep_icao":"EFHK","dep_terminal":"2","dep_gate":"52",
     "dep_time":"2026-12-23 15:30","dep_time_ts":1798032600,"dep_time_utc":"2026-12-23 13:30",
     "dep_estimated_utc":"2026-12-23 13:45",
     "arr_iata":"JFK","arr_icao":"KJFK","arr_time_utc":"2026-12-23 23:40","arr_time_ts":1798069200,
     "arr_estimated_ts":1798070400,"duration":550,"dep_delayed":15,"arr_delayed":20,
     "model":"Airbus A350-900","manufacturer":"AIRBUS","msn":"0123","engine":"jet","engine_count":"2","built":2015,"age":11,
     "status":"en-route","updated":1798040000}}
    """

    static func error(_ code: String) -> String { #"{"error":{"message":"msg for \#(code)","code":"\#(code)"}}"# }
}

// MARK: - Decoding

@Suite("AirLabs decoding")
struct DecodingTests {
    @Test func flightsKeepsUnitsAndSkipsBadRows() async throws {
        let (client, _) = makeClient(MockTransport([.json(Fixture.flights)]))
        let list = try await client.flights(in: [helBox], kind: .manual, policy: policy)
        #expect(list.count == 2)   // no-position, invalid-lat and non-object rows dropped
        let ay = try #require(list.first { $0.hex == "461F2A" })
        #expect(ay.altitudeMeters == 7078)         // metres, unconverted
        #expect(ay.groundSpeedKmh == 775)          // km/h, unconverted
        #expect(ay.verticalSpeedKmh == -7.8)
        #expect(ay.flightIATA == "AY1" && ay.registration == "OH-LZA" && ay.aircraftICAO == "A359")
        #expect(ay.departureIATA == "HEL" && ay.arrivalIATA == "JFK")
        #expect(ay.updated == Date(timeIntervalSince1970: 1_798_000_000))
        // Strings-as-numbers are accepted; absent fields stay nil.
        let other = try #require(list.first { $0.hex == "4CA123" })
        #expect(other.altitudeMeters == 3500 && other.headingDegrees == 90)
        #expect(other.registration == nil && other.flightIATA == nil && other.arrivalIATA == nil)
    }

    @Test func detailUsesUTCTimesAndPrefersEstimates() async throws {
        let (client, _) = makeClient(MockTransport([.json(Fixture.flightDetail)]))
        let d = try #require(try await client.flight(.iata("AY1"), kind: .manual, policy: policy))
        #expect(d.model == "Airbus A350-900" && d.manufacturer == "AIRBUS")
        #expect(d.engineCount == 2 && d.builtYear == 2015)
        #expect(d.departure.scheduled == Date(timeIntervalSince1970: 1_798_032_600))   // _ts wins
        // "_utc" parsed as UTC when no _ts: 2026-12-23 13:45 UTC
        #expect(d.departure.estimated == Date(timeIntervalSince1970: 1_798_032_600 + 15 * 60))
        #expect(d.arrival.estimated == Date(timeIntervalSince1970: 1_798_070_400))
        let countdown = try #require(d.arrivalForCountdown)
        #expect(countdown.isEstimate && countdown.date == d.arrival.estimated)
        #expect(d.durationMinutes == 550 && d.arrival.delayMinutes == 20)
        #expect(d.position?.altitudeMeters == 10668)
    }

    @Test func detailWithoutArrivalTimesHasNoCountdown() async throws {
        let body = #"{"response":{"flight_iata":"XX1","status":"scheduled"}}"#
        let (client, _) = makeClient(MockTransport([.json(body)]))
        let d = try #require(try await client.flight(.iata("XX1"), kind: .manual, policy: policy))
        #expect(d.arrivalForCountdown == nil)
        #expect(d.position == nil)
    }

    @Test func scheduledOnlyCountdownIsMarkedNotEstimate() async throws {
        let body = #"{"response":{"flight_iata":"XX2","arr_time_utc":"2026-12-21 10:00"}}"#
        let (client, _) = makeClient(MockTransport([.json(body)]))
        let d = try #require(try await client.flight(.iata("XX2"), kind: .manual, policy: policy))
        #expect(d.arrivalForCountdown?.isEstimate == false)
    }

    @Test func bareArrayWithoutEnvelopeIsAccepted() async throws {
        let (client, _) = makeClient(MockTransport([.json(#"[{"hex":"abc","lat":1,"lng":2}]"#)]))
        let list = try await client.flights(in: [helBox], kind: .manual, policy: policy)
        #expect(list.count == 1)
    }

    @Test func invalidJSONIsReportedAndCounted() async throws {
        let t = MockTransport([.json("<html>oops</html>")])
        let (client, quota) = makeClient(t)
        await #expect(throws: AirLabsError.invalidResponse("unreadable JSON")) {
            try await client.flights(in: [helBox], kind: .manual, policy: policy)
        }
        #expect(await quota.status(policy: policy).usedToday == 1)
    }

    @Test func notFoundMeansNoResults() async throws {
        let (client, quota) = makeClient(MockTransport([.json(Fixture.error("not_found")), .json(Fixture.error("not_found"))]))
        #expect(try await client.flights(matching: .registration("N-NONE"), kind: .manual, policy: policy).isEmpty)
        #expect(try await client.flight(.icao("NONE1"), kind: .manual, policy: policy) == nil)
        #expect(await quota.status(policy: policy).usedToday == 2)
    }
}

// MARK: - Requests

@Suite("AirLabs requests")
struct RequestTests {
    @Test func bboxRequestShape() async throws {
        let t = MockTransport([.json(Fixture.flights)])
        let (client, _) = makeClient(t)
        _ = try await client.flights(in: [helBox], kind: .manual, policy: policy)
        let url = try #require(t.requests.first?.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        #expect(url.scheme == "https" && url.host == "airlabs.co" && url.path == "/api/v9/flights")
        #expect(items.first { $0.name == "bbox" }?.value == "59.9000,24.3000,60.6000,25.6000")
        #expect(items.first { $0.name == "_fields" }?.value == AirLabsClient.flightsFields)
        #expect(items.first { $0.name == "api_key" }?.value == testKey)
    }

    @Test func queryParameters() async throws {
        let t = MockTransport([.json("[]"), .json("[]"), .json("[]")])
        let (client, _) = makeClient(t)
        _ = try await client.flights(matching: .registration("oh-lza"), kind: .manual, policy: policy)
        _ = try await client.flights(matching: .flightICAO("fin1"), kind: .manual, policy: policy)
        _ = try await client.flight(.iata("ay1"), kind: .manual, policy: policy)
        let q = t.requests.map { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)!.queryItems! }
        #expect(q[0].contains(URLQueryItem(name: "reg_number", value: "OH-LZA")))
        #expect(q[1].contains(URLQueryItem(name: "flight_icao", value: "FIN1")))
        #expect(q[2].contains(URLQueryItem(name: "flight_iata", value: "AY1")))
        #expect(t.requests[2].url!.path == "/api/v9/flight")
    }

    @Test func cacheAvoidsDuplicateRequests() async throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_798_000_000))
        let t = MockTransport([.json(Fixture.flights), .json(Fixture.flights)])
        let (client, quota) = makeClient(t, clock: clock)
        _ = try await client.flights(in: [helBox], kind: .manual, policy: policy)
        _ = try await client.flights(in: [helBox], kind: .manual, policy: policy)
        #expect(t.count == 1)
        clock.advance(61)
        _ = try await client.flights(in: [helBox], kind: .manual, policy: policy)
        #expect(t.count == 2)
        #expect(await quota.status(policy: policy).usedToday == 2)
    }

    @Test func concurrentIdenticalRequestsAreMerged() async throws {
        let t = MockTransport([.delayed(Fixture.flights, ms: 150)])
        let (client, quota) = makeClient(t)
        async let a = client.flights(in: [helBox], kind: .manual, policy: policy)
        async let b = client.flights(in: [helBox], kind: .manual, policy: policy)
        let (ra, rb) = try await (a, b)
        #expect(ra.count == rb.count)
        #expect(t.count == 1)
        #expect(await quota.status(policy: policy).usedToday == 1)
    }

    @Test func missingKeySendsNothing() async {
        let t = MockTransport([])
        let (client, quota) = makeClient(t, key: nil)
        await #expect(throws: AirLabsError.missingAPIKey) {
            try await client.flights(in: [helBox], kind: .manual, policy: policy)
        }
        #expect(t.count == 0)
        #expect(await quota.status(policy: policy).usedToday == 0)
    }

    @Test func antimeridianBatchIsCheckedAsAWhole() async throws {
        let t = MockTransport([])
        let tight = QuotaPolicy(monthlyLimit: 950, dailyLimit: 1, automaticDailyLimit: 1, resetDay: 1)
        let (client, _) = makeClient(t)
        let boxes = BoundingBox.boxes(around: Coordinate(latitude: -17.7, longitude: 179.9), radiusMeters: 50_000)
        #expect(boxes.count == 2)
        await #expect(throws: AirLabsError.quotaExhausted(.dailyLimitReached(limit: 1))) {
            try await client.flights(in: boxes, kind: .manual, policy: tight)
        }
        #expect(t.count == 0)
    }
}

// MARK: - Errors

@Suite("AirLabs errors")
struct ErrorTests {
    @Test(arguments: [
        ("unknown_api_key", AirLabsError.invalidAPIKey),
        ("expired_api_key", .expiredAPIKey),
        ("minute_limit_exceeded", .minuteLimitExceeded),
        ("hour_limit_exceeded", .hourLimitExceeded),
        ("month_limit_exceeded", .monthLimitExceeded),
        ("wrong_params", .invalidParameters("msg for wrong_params")),
        ("unknown_method", .unknownMethod),
        ("internal_error", .internalServerError),
        ("something_new", .unknownAPIError(code: "something_new", message: "msg for something_new")),
    ])
    func mapsEveryDocumentedCode(code: String, expected: AirLabsError) async {
        let (client, quota) = makeClient(MockTransport([.json(Fixture.error(code), status: 200)]))
        await #expect(throws: expected) { try await client.flights(in: [helBox], kind: .manual, policy: policy) }
        let s = await quota.status(policy: policy)
        #expect(s.usedToday == 1 && s.failedThisPeriod == 1)
        #expect(!expected.userMessage.isEmpty)
    }

    @Test func rejectedKeyStopsFurtherRequestsUntilChanged() async throws {
        let t = MockTransport([.json(Fixture.error("unknown_api_key")), .json("[]")])
        let (client, _) = makeClient(t)
        await #expect(throws: AirLabsError.invalidAPIKey) { try await client.flights(in: [helBox], kind: .manual, policy: policy) }
        await #expect(throws: AirLabsError.keyRejectedEarlier) {
            try await client.flights(matching: .hex("abc"), kind: .manual, policy: policy)
        }
        #expect(t.count == 1)
        await client.keyDidChange()
        _ = try await client.flights(matching: .hex("abc"), kind: .manual, policy: policy)
        #expect(t.count == 2)
    }

    @Test func minuteLimitPausesRequests() async throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_798_000_000))
        let t = MockTransport([.json(Fixture.error("minute_limit_exceeded")), .json("[]")])
        let (client, _) = makeClient(t, clock: clock)
        await #expect(throws: AirLabsError.minuteLimitExceeded) { try await client.flights(in: [helBox], kind: .manual, policy: policy) }
        await #expect(throws: AirLabsError.self) { try await client.flights(matching: .hex("a"), kind: .manual, policy: policy) }
        #expect(t.count == 1)
        clock.advance(66)
        _ = try await client.flights(matching: .hex("a"), kind: .manual, policy: policy)
        #expect(t.count == 2)
    }

    @Test func monthLimitPausesUntilReset() async throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_798_000_000))   // 2026-12-23 UTC
        let t = MockTransport([.json(Fixture.error("month_limit_exceeded"))])
        let (client, quota) = makeClient(t, clock: clock)
        await #expect(throws: AirLabsError.monthLimitExceeded) { try await client.flights(in: [helBox], kind: .manual, policy: policy) }
        let s = await quota.status(policy: policy)
        #expect(s.pausedUntil == s.nextReset)
    }

    @Test func httpErrorWithoutBody() async {
        let (client, _) = makeClient(MockTransport([.json("", status: 503)]))
        await #expect(throws: AirLabsError.http(status: 503)) { try await client.flights(in: [helBox], kind: .manual, policy: policy) }
    }

    @Test func networkErrorDoesNotLeakKeyAndIsCounted() async {
        let url = URL(string: "https://airlabs.co/api/v9/flights?api_key=\(testKey)")!
        let err = URLError(.notConnectedToInternet, userInfo: [NSURLErrorFailingURLErrorKey: url, NSURLErrorFailingURLStringErrorKey: url.absoluteString])
        let (client, quota) = makeClient(MockTransport([.failure(err)]))
        do {
            _ = try await client.flights(in: [helBox], kind: .manual, policy: policy)
            Issue.record("expected failure")
        } catch {
            let text = "\(error) \(error.localizedDescription) \(String(reflecting: error))"
            #expect(!text.contains(testKey))
            #expect(error as? AirLabsError == .network(code: URLError.notConnectedToInternet.rawValue, description: "you appear to be offline."))
        }
        let s = await quota.status(policy: policy)
        #expect(s.usedToday == 1 && s.failedThisPeriod == 1)
    }

    @Test func serverMessageIsScrubbedOfKey() async {
        let body = #"{"error":{"message":"bad key \#(testKey)","code":"wrong_params"}}"#
        let (client, _) = makeClient(MockTransport([.json(body)]))
        do { _ = try await client.flights(in: [helBox], kind: .manual, policy: policy) } catch {
            #expect(!(error as! AirLabsError).userMessage.contains(testKey))
        }
    }
}

// MARK: - Quota

@Suite("Quota")
struct QuotaTests {
    @Test func dailyAutomaticAndMonthlyLimits() async throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_798_000_000))
        let quota = QuotaManager(storage: InMemoryQuotaStorage(), calendar: utcCalendar, now: { clock.now })
        let p = QuotaPolicy(monthlyLimit: 40, dailyLimit: 5, automaticDailyLimit: 3, resetDay: 1)
        for _ in 0..<3 { try await quota.reserve(.flights, kind: .automatic, policy: p) }
        await #expect(throws: AirLabsError.quotaExhausted(.automaticBudgetReached(limit: 3))) {
            try await quota.reserve(.flights, kind: .automatic, policy: p)
        }
        // Manual calls still have their reserved share.
        try await quota.reserve(.flight, kind: .manual, policy: p)
        try await quota.reserve(.flights, kind: .manual, policy: p)
        await #expect(throws: AirLabsError.quotaExhausted(.dailyLimitReached(limit: 5))) {
            try await quota.reserve(.flights, kind: .manual, policy: p)
        }
        let s = await quota.status(policy: p)
        #expect(s.usedToday == 5 && s.automaticToday == 3)
        #expect(s.byEndpoint[.flights] == 4 && s.byEndpoint[.flight] == 1)
        #expect(s.remainingToday == 0 && s.remainingThisPeriod == 35)
        // Next day: daily resets, monthly keeps counting.
        clock.advance(86_400)
        for _ in 0..<5 { try await quota.reserve(.flights, kind: .manual, policy: p) }
        clock.advance(86_400)
        for _ in 0..<5 { try await quota.reserve(.flights, kind: .manual, policy: p) }
        #expect(await quota.status(policy: p).usedThisPeriod == 15)
    }

    @Test func monthlyCapIsNeverExceeded() async throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_798_000_000))
        let quota = QuotaManager(storage: InMemoryQuotaStorage(), calendar: utcCalendar, now: { clock.now })
        let p = QuotaPolicy(monthlyLimit: 5_000, dailyLimit: 2_000, automaticDailyLimit: 2_000, resetDay: 1)
        #expect(p.monthlyLimit == 1_000)   // clamped to the plan
        var sent = 0
        for _ in 0..<1_200 {
            do { try await quota.reserve(.flights, kind: .manual, policy: p); sent += 1 } catch { break }
        }
        #expect(sent == 1_000)
    }

    @Test func externalUsageCountsTowardsMonth() async throws {
        let clock = Clock(Date(timeIntervalSince1970: 1_798_000_000))
        let quota = QuotaManager(storage: InMemoryQuotaStorage(), calendar: utcCalendar, now: { clock.now })
        let p = QuotaPolicy(monthlyLimit: 950, dailyLimit: 30, automaticDailyLimit: 20, resetDay: 1)
        await quota.setExternalUsage(949, policy: p)
        try await quota.reserve(.flights, kind: .manual, policy: p)
        await #expect(throws: AirLabsError.self) { try await quota.reserve(.flights, kind: .manual, policy: p) }
        #expect(await quota.status(policy: p).usedThisPeriod == 950)
    }

    @Test func periodBoundaries() {
        let cal = QuotaCalendar(calendar: utcCalendar)
        func d(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
        #expect(cal.periodStart(containing: d("2027-03-03T10:00:00Z"), resetDay: 15) == d("2027-02-15T00:00:00Z"))
        #expect(cal.periodStart(containing: d("2027-03-15T00:00:00Z"), resetDay: 15) == d("2027-03-15T00:00:00Z"))
        #expect(cal.nextReset(after: d("2027-03-20T00:00:00Z"), resetDay: 15) == d("2027-04-15T00:00:00Z"))
        #expect(cal.periodStart(containing: d("2027-01-10T00:00:00Z"), resetDay: 28) == d("2026-12-28T00:00:00Z"))
    }

    @Test func newPeriodStartsFromZero() async throws {
        let clock = Clock(ISO8601DateFormatter().date(from: "2027-01-31T12:00:00Z")!)
        let quota = QuotaManager(storage: InMemoryQuotaStorage(), calendar: utcCalendar, now: { clock.now })
        for _ in 0..<10 { try await quota.reserve(.flights, kind: .manual, policy: policy) }
        clock.advance(86_400)   // Feb 1 → new period (reset day 1)
        let s = await quota.status(policy: policy)
        #expect(s.usedThisPeriod == 0 && s.usedToday == 0)
    }

    @Test func persistsAcrossInstances() async throws {
        let storage = InMemoryQuotaStorage()
        let clock = Clock(Date(timeIntervalSince1970: 1_798_000_000))
        let q1 = QuotaManager(storage: storage, calendar: utcCalendar, now: { clock.now })
        for _ in 0..<7 { try await q1.reserve(.flights, kind: .manual, policy: policy) }
        await q1.recordFailure()
        let q2 = QuotaManager(storage: storage, calendar: utcCalendar, now: { clock.now })
        let s = await q2.status(policy: policy)
        #expect(s.usedToday == 7 && s.failedThisPeriod == 1)
    }

    @Test func autoRefreshPolicy() {
        let c = Coordinate(latitude: 60, longitude: 25)
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(RefreshPolicy.shouldAutoRefresh(lastFetch: nil, lastCenter: nil, now: t, center: c, interval: 300, radiusMeters: 46_000))
        #expect(!RefreshPolicy.shouldAutoRefresh(lastFetch: t, lastCenter: c, now: t.addingTimeInterval(100), center: c, interval: 300, radiusMeters: 46_000))
        #expect(RefreshPolicy.shouldAutoRefresh(lastFetch: t, lastCenter: c, now: t.addingTimeInterval(301), center: c, interval: 300, radiusMeters: 46_000))
        let moved = Geo.destination(from: c, bearingDegrees: 0, distanceMeters: 20_000)
        #expect(RefreshPolicy.shouldAutoRefresh(lastFetch: t, lastCenter: c, now: t.addingTimeInterval(10), center: moved, interval: 300, radiusMeters: 46_000))
    }
}
