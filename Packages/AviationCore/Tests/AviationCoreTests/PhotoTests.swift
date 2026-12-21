import Foundation
import Testing
import ImageIO
import UniformTypeIdentifiers
@testable import AviationCore

/// Shape of a real Commons response (formatversion=2), with invented content.
private func commonsJSON(_ files: [(title: String, license: String?, w: Int, h: Int, mime: String)]) -> Data {
    let pages = files.enumerated().map { i, f -> [String: Any] in
        var meta: [String: Any] = ["Artist": ["value": "<a href=\"//commons.wikimedia.org/wiki/User:Ex\">Jane &amp; Co</a>"],
                                   "AttributionRequired": ["value": "true"],
                                   "LicenseUrl": ["value": "//creativecommons.org/licenses/by-sa/4.0"]]
        if let l = f.license { meta["LicenseShortName"] = ["value": l] }
        return ["pageid": i, "ns": 6, "title": "File:\(f.title)",
                "imageinfo": [["thumburl": "https://upload.wikimedia.org/thumb/\(i).jpg", "thumbwidth": f.w, "thumbheight": f.h,
                               "url": "https://upload.wikimedia.org/\(i).jpg", "descriptionurl": "https://commons.wikimedia.org/wiki/File:\(i)",
                               "mime": f.mime, "extmetadata": meta]]]
    }
    return try! JSONSerialization.data(withJSONObject: ["batchcomplete": true, "query": ["pages": pages]])
}

private final class Recorder: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    var replies: [Data]
    init(_ replies: [Data]) { self.replies = replies }
    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        let body = replies.isEmpty ? Data("{}".utf8) : replies.removeFirst()
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct PhotoLicenseTests {
    @Test func acceptsFreeLicences() {
        for l in ["CC BY-SA 2.0", "CC BY 4.0", "CC BY-SA 3.0 de", "CC0", "Public domain", "PD-self", "CC-BY-SA-4.0"] {
            #expect(PhotoLicensePolicy.isAcceptable(l), "\(l)")
        }
    }
    @Test func rejectsRestrictedOrUnknown() {
        for l in [nil, "", "CC BY-NC 2.0", "CC BY-NC-SA 4.0", "CC BY-ND 4.0", "GFDL", "Fair use", "All rights reserved", "Copyrighted"] as [String?] {
            #expect(!PhotoLicensePolicy.isAcceptable(l), "\(l ?? "nil")")
        }
    }
}

@Suite struct PhotoMatchingTests {
    @Test func requiresRegistrationAsToken() {
        #expect(PhotoMatching.titleMatches("Airbus A350-941 'OH-LWA' Finnair (21848480474).jpg", registration: "oh-lwa"))
        #expect(PhotoMatching.titleMatches("Finnair A350 OHLWA at HEL.jpg", registration: "OH-LWA"))
        #expect(!PhotoMatching.titleMatches("Finnair OH-LWAB.jpg", registration: "OH-LWA"))      // different registration
        #expect(!PhotoMatching.titleMatches("XOH-LWA.jpg", registration: "OH-LWA"))
        #expect(!PhotoMatching.titleMatches("A350 cabin Finnair.jpg", registration: "OH-LWA"))   // category member, no reg
        #expect(!PhotoMatching.titleMatches("OH-LWA cockpit.jpg", registration: "OH-LWA"))       // interior
        #expect(!PhotoMatching.titleMatches("anything.jpg", registration: "N1"))                 // too short to be safe
    }
}

@Suite struct CommonsProviderTests {
    @Test func picksLicensedMatchingLandscapePhoto() {
        let data = commonsJSON([
            ("A350 cabin Finnair.jpg", "CC0", 640, 361, "image/jpeg"),
            ("OH-LWA tail.jpg", "CC BY-NC 2.0", 640, 427, "image/jpeg"),
            ("OH-LWA portrait.jpg", "CC BY 4.0", 427, 640, "image/jpeg"),
            ("Airbus A350 'OH-LWA' Finnair.jpg", "CC BY-SA 2.0", 640, 427, "image/jpeg"),
            ("OH-LWA livery.svg", "CC0", 640, 427, "image/svg+xml"),
        ])
        let parsed = WikimediaCommonsPhotoProvider.parse(data)
        #expect(parsed.count == 3)   // NC and SVG removed at parse time
        let best = WikimediaCommonsPhotoProvider.best(parsed, registration: "OH-LWA")
        #expect(best?.title == "Airbus A350 'OH-LWA' Finnair.jpg")
        #expect(best?.registration == "OH-LWA")
        #expect(best?.author == "Jane & Co")
        #expect(best?.licenseURL?.scheme == "https")
        #expect(best?.shortCredit == "© Jane & Co · CC BY-SA 2.0")
    }

    @Test func fallsBackToSearchAndSendsOnlyRegistration() async throws {
        let none = commonsJSON([("Some other plane.jpg", "CC0", 640, 400, "image/jpeg")])
        let hit = commonsJSON([("D-AIXA Lufthansa.jpg", "CC BY 4.0", 800, 500, "image/jpeg")])
        let t = Recorder([none, hit])
        let p = WikimediaCommonsPhotoProvider(transport: t)
        let photo = try await p.photo(registration: "d-aixa")
        #expect(photo?.title == "D-AIXA Lufthansa.jpg")
        #expect(t.requests.count == 2)
        let urls = t.requests.map { $0.url!.absoluteString }
        #expect(urls.allSatisfy { $0.hasPrefix("https://commons.wikimedia.org/w/api.php?") })
        #expect(urls[0].contains("Category:D-AIXA%20(aircraft)"))
        #expect(urls[1].contains("generator=search"))
        #expect(t.requests.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent")?.contains("@") == false })
    }

    @Test func noRequestForUnusableRegistration() async throws {
        let t = Recorder([])
        #expect(try await WikimediaCommonsPhotoProvider(transport: t).photo(registration: " - ") == nil)
        #expect(t.requests.isEmpty)
    }

    @Test func malformedResponseYieldsNothing() {
        #expect(WikimediaCommonsPhotoProvider.parse(Data("not json".utf8)).isEmpty)
        #expect(WikimediaCommonsPhotoProvider.parse(Data("{\"batchcomplete\":true}".utf8)).isEmpty)
    }
}

@Suite struct PhotoCacheTests {
    let photo = AircraftPhoto(registration: "OH-LWA", imageURL: URL(string: "https://upload.wikimedia.org/x.jpg")!,
                              licenseName: "CC BY-SA 2.0", source: "Wikimedia Commons")

    @Test func lookupCacheExpiresAndPersists() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = dir.appendingPathComponent("lookups.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let cache = PhotoLookupCache(fileURL: file)
        await cache.store(.found(photo), for: "oh-lwa", now: t0)
        await cache.store(.none, for: "N123", now: t0)
        #expect(await cache.entry(for: "OH-LWA", now: t0.addingTimeInterval(86_400)) == .found(photo))
        #expect(await cache.entry(for: "N123", now: t0.addingTimeInterval(6 * 86_400)) == PhotoLookupCache.Entry.none)
        #expect(await cache.entry(for: "N123", now: t0.addingTimeInterval(8 * 86_400)) == nil)     // retry "none" after a week
        #expect(await cache.entry(for: "OH-LWA", now: t0.addingTimeInterval(31 * 86_400)) == nil)
        let reloaded = PhotoLookupCache(fileURL: file)
        #expect(await reloaded.entry(for: "OH-LWA", now: t0) == .found(photo))
    }

    @Test func fileStoreDownscalesKeepsAspectAndEvicts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = PhotoFileStore(directory: dir, maxFiles: 2)
        let png = try #require(makePNG(width: 1600, height: 1000))
        #expect(store.store(png, for: "A"))
        let out = try Data(contentsOf: store.fileURL(for: "A"))
        let src = try #require(CGImageSourceCreateWithData(out as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        #expect(props[kCGImagePropertyPixelWidth] as? Int == 480)
        #expect(props[kCGImagePropertyPixelHeight] as? Int == 300)
        #expect(!store.store(Data("garbage".utf8), for: "B"))
        store.store(png, for: "B"); Thread.sleep(forTimeInterval: 0.02)
        store.store(png, for: "C")
        #expect(store.files().count == 2)
        #expect(!store.hasImage(for: "A"))   // oldest evicted
        #expect(PhotoFileStore.key(for: "oh-lwa ") == "OH-LWA")
    }

    private func makePNG(width: Int, height: Int) -> Data? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let img = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
        return out as Data
    }
}

@Suite struct TypePhotoTests {
    @Test func directoryDecodesKnownCodesOnly() {
        #expect(AircraftTypeDirectory.name(icao: "a359") == "Airbus A350-900")
        #expect(AircraftTypeDirectory.name(icao: "B38M") == "Boeing 737 MAX 8")
        #expect(AircraftTypeDirectory.name(icao: "ZZZZ") == nil)
        #expect(AircraftTypeDirectory.name(icao: nil) == nil)
    }

    @Test func typeMatchingRules() {
        #expect(PhotoMatching.typeScore(title: "Finnair Airbus A350-941 OH-LWB.jpg", model: "Airbus A350-900") == 2)
        #expect(PhotoMatching.typeScore(title: "Airbus A350-1041 F-HTYA.jpg", model: "Airbus A350-900") == 1)  // family only
        #expect(PhotoMatching.typeScore(title: "Airbus A3500 concept.jpg", model: "Airbus A350-900") == nil)
        #expect(PhotoMatching.typeScore(title: "A350 cabin.jpg", model: "Airbus A350-900") == nil)
        // Numbers-only families need the manufacturer too.
        #expect(PhotoMatching.typeScore(title: "Finnair ATR 72-500 OH-ATB.jpg", model: "ATR 72-600") == 1)
        #expect(PhotoMatching.typeScore(title: "Route 72 bus.jpg", model: "ATR 72-600") == nil)
        #expect(PhotoMatching.typeScore(title: "Ryanair Boeing 737 MAX 8 EI-HEA.jpg", model: "Boeing 737 MAX 8") == 2)
        #expect(PhotoMatching.typeScore(title: "737 at night.jpg", model: "Boeing 737 MAX 8") == nil)
    }

    @Test func typeProviderLabelsResultAsSimilar() async throws {
        let hit = commonsJSON([("Airbus A350-941 OH-LWB.jpg", "CC BY 2.0", 800, 500, "image/jpeg"),
                               ("Airbus A350-1041.jpg", "CC BY 2.0", 1200, 800, "image/jpeg")])
        let t = Recorder([hit])
        let photo = try await WikimediaCommonsPhotoProvider(transport: t).photo(model: "Airbus A350-900")
        #expect(photo?.title == "Airbus A350-941 OH-LWB.jpg")      // exact variant beats the larger family match
        #expect(photo?.similarTypeName == "Airbus A350-900")
        #expect(t.requests.count == 1)
        #expect(PhotoFileStore.typeKey(for: "Airbus A350-900") == "TYPE-AIRBUSA350-900")
    }

    @Test func activityStateFlagsSimilarPhotoAndDecodesOldContent() throws {
        var photo = AircraftPhoto(registration: "", imageURL: URL(string: "https://upload.wikimedia.org/a.jpg")!,
                                  licenseName: "CC BY 2.0", source: "Wikimedia Commons")
        photo.similarTypeName = "Airbus A350-900"
        let a = Aircraft(hex: "461f2a", aircraftICAO: "A359", coordinate: .init(latitude: 60, longitude: 25))
        let t = TrackedTarget(aircraft: a, startedAt: .now, lastSeenAt: .now)
        let s = FlightActivityState.make(target: t, detail: nil, isManual: false, isDemo: false, altitudeUnit: .feet,
                                         speedUnit: .knots, photoKey: "TYPE-AIRBUSA350-900", photo: photo)
        #expect(s.photoIsSimilarType == true)
        #expect(s.aircraftTitle == "Airbus A350-900")             // decoded from the ICAO type, no API call
        // Content encoded by the previous version (no photoIsSimilarType key) still decodes.
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        json.removeValue(forKey: "photoIsSimilarType")
        let old = try JSONDecoder().decode(FlightActivityState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.photoIsSimilarType == nil)
    }
}

@Suite struct PhotoProviderErrorTests {
    @Test func serviceErrorThrowsInsteadOfMeaningNoPhoto() async {
        let busy = Data(#"{"error":{"code":"cirrussearch-too-busy-error","info":"Search is currently too busy."}}"#.utf8)
        let p = WikimediaCommonsPhotoProvider(transport: Recorder([busy, busy, busy]), busyRetryDelays: [.zero, .zero])
        await #expect(throws: PhotoProviderError.service("cirrussearch-too-busy-error")) {
            _ = try await p.photo(model: "Airbus A350-900")
        }
    }

    @Test func busyIsRetriedThenSucceeds() async throws {
        let busy = Data(#"{"error":{"code":"cirrussearch-too-busy-error"}}"#.utf8)
        let hit = commonsJSON([("Airbus A350-941 OH-LWB.jpg", "CC BY 2.0", 800, 500, "image/jpeg")])
        let t = Recorder([busy, hit])
        let photo = try await WikimediaCommonsPhotoProvider(transport: t, busyRetryDelays: [.zero]).photo(model: "Airbus A350-900")
        #expect(photo?.similarTypeName == "Airbus A350-900")
        #expect(t.requests.count == 2)
    }

    @Test func otherErrorsAreNotRetried() async {
        let bad = Data(#"{"error":{"code":"badvalue"}}"#.utf8)
        let t = Recorder([bad, bad])
        await #expect(throws: PhotoProviderError.service("badvalue")) {
            _ = try await WikimediaCommonsPhotoProvider(transport: t, busyRetryDelays: [.zero]).photo(model: "Airbus A350-900")
        }
        #expect(t.requests.count == 1)
    }
}

/// Live check against Wikimedia Commons (free, no key). Off by default; run with AVIATIONLIVE_NETWORK_TESTS=1.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AVIATIONLIVE_NETWORK_TESTS"] == "1"))
struct LiveCommonsTests {
    let provider = WikimediaCommonsPhotoProvider(transport: URLSession(configuration: .ephemeral))

    @Test func exactRegistration() async throws {
        let p = try #require(try await provider.photo(registration: "OH-LWA"))
        #expect(PhotoMatching.titleMatches(p.title ?? "", registration: "OH-LWA"))
        #expect(PhotoLicensePolicy.isAcceptable(p.licenseName) && p.similarTypeName == nil)
    }

    @Test func similarType() async throws {
        let p = try #require(try await provider.photo(model: "Airbus A350-900"))
        #expect(p.similarTypeName == "Airbus A350-900")
        #expect(PhotoMatching.typeScore(title: p.title ?? "", model: "Airbus A350-900") != nil)
        #expect(PhotoLicensePolicy.isAcceptable(p.licenseName))
    }
}
