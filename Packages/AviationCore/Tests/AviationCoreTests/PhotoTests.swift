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
