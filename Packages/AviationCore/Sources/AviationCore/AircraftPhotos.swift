import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Model

/// A photo of one specific airframe, with everything needed to credit it.
public struct AircraftPhoto: Codable, Hashable, Sendable {
    public var registration: String
    /// Source file title, used to check that the photo names this registration.
    public var title: String?
    public var imageURL: URL
    /// Page describing the file (author, full licence). Shown as "View source".
    public var pageURL: URL?
    public var author: String?
    public var licenseName: String
    public var licenseURL: URL?
    public var attributionRequired: Bool
    public var source: String
    public var width: Int?
    public var height: Int?
    /// Set when this is a photo of *another* aircraft of the same type (e.g. "Airbus A350-900"); nil when it shows
    /// the exact registration. Always disclosed in the UI.
    public var similarTypeName: String?

    public init(registration: String, title: String? = nil, imageURL: URL, pageURL: URL? = nil, author: String? = nil, licenseName: String,
                licenseURL: URL? = nil, attributionRequired: Bool = true, source: String, width: Int? = nil, height: Int? = nil) {
        self.registration = registration; self.title = title; self.imageURL = imageURL; self.pageURL = pageURL; self.author = author
        self.licenseName = licenseName; self.licenseURL = licenseURL; self.attributionRequired = attributionRequired
        self.source = source; self.width = width; self.height = height
    }

    /// Short credit for small spaces, e.g. "© Alan Wilson · CC BY-SA 2.0".
    public var shortCredit: String {
        let who = author.map { "© \($0)" } ?? "Unknown author"
        return "\(who) · \(licenseName)"
    }
}

public enum PhotoProviderError: Error, Equatable {
    /// The photo service answered with an error (busy, rate limited, bad request).
    case service(String)
}

/// A source of airframe photos. Implementations must only return photos whose licence permits display in this app.
public protocol AircraftPhotoProvider: Sendable {
    var name: String { get }
    func photo(registration: String) async throws -> AircraftPhoto?
    /// A photo of any aircraft of this model, used only when no exact-registration photo exists.
    func photo(model: String) async throws -> AircraftPhoto?
}

extension AircraftPhotoProvider {
    public func photo(model: String) async throws -> AircraftPhoto? { nil }
}

// MARK: - Licence and matching rules

public enum PhotoLicensePolicy {
    /// Accepted: public domain, CC0, CC BY and CC BY-SA (any version), always shown with author and licence.
    /// Rejected: NonCommercial and NoDerivatives (the image is resized and cropped), GFDL-only (needs the full licence
    /// text alongside), "fair use", and anything unrecognised.
    public static func isAcceptable(_ licenseShortName: String?) -> Bool {
        guard let raw = licenseShortName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return false }
        let l = raw.uppercased()
        if l.contains("NC") && l.contains("CC") { return false }
        if l.contains("-ND") || l.contains(" ND") { return false }
        if l == "CC0" || l.hasPrefix("CC0 ") || l.hasPrefix("CC-ZERO") { return true }
        if l.hasPrefix("PUBLIC DOMAIN") || l.hasPrefix("PD") { return true }
        let compact = l.replacingOccurrences(of: "-", with: " ")
        return compact.hasPrefix("CC BY ") || compact == "CC BY" || compact.hasPrefix("CC BY SA")
    }
}

public enum PhotoMatching {
    /// Words in a file title that suggest the photo is not an exterior view of the airframe.
    static let excludedWords = ["cabin", "cockpit", "interior", "seat", "galley", "lavatory", "engine", "flight deck",
                                "menu", "wing view", "window view", "tail detail", "model", "toy", "diecast"]

    /// Normalised form used for comparison and file names: upper-case letters, digits and hyphens.
    public static func normalize(_ registration: String) -> String {
        String(registration.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" })
    }

    /// True when the file title contains the registration as a whole token (with or without its hyphen) and does not
    /// look like an interior or detail shot. Category membership alone is never enough.
    public static func titleMatches(_ title: String, registration: String) -> Bool {
        let reg = normalize(registration)
        guard reg.count >= 3 else { return false }
        let upper = title.uppercased()
        let lower = title.lowercased()
        if excludedWords.contains(where: { lower.contains($0) }) { return false }
        let variants = Set([reg, reg.replacingOccurrences(of: "-", with: "")]).filter { $0.count >= 3 }
        return variants.contains { containsToken(upper, $0) }
    }

    /// Type matching for "similar aircraft" photos. Returns nil to reject, otherwise a score (2 = exact variant).
    /// Requires the family code as a whole token (A350, 737, CRJ900); a numbers-only family such as ATR "72" must
    /// also have the manufacturer in the title.
    public static func typeScore(title: String, model: String) -> Int? {
        let lower = title.lowercased()
        if excludedWords.contains(where: { lower.contains($0) }) { return nil }
        let words = model.uppercased().split(separator: " ").map(String.init)
        guard let tokenIndex = words.firstIndex(where: { $0.contains(where: \.isNumber) }) else { return nil }
        let token = words[tokenIndex]                                   // "A350-900", "737", "72-600", "CRJ900"
        let family = String(token.split(separator: "-").first ?? Substring(token))
        let upper = title.uppercased()
        guard containsFamily(upper, family) else { return nil }
        if family.allSatisfy(\.isNumber), family.count < 3 || tokenIndex > 0 {
            guard let maker = words.first, tokenIndex > 0, upper.contains(maker) else { return nil }
        }
        // Variant hint: "A350-9" for A350-900, "MAX 8" for 737 MAX 8.
        var hint: String?
        if let dash = token.firstIndex(of: "-"), token.index(after: dash) < token.endIndex {
            hint = String(token[...token.index(after: dash)])
        } else if tokenIndex + 1 < words.count {
            hint = words[(tokenIndex + 1)...].joined(separator: " ")
        }
        if let hint, upper.contains(hint) || upper.replacingOccurrences(of: " ", with: "").contains(hint.replacingOccurrences(of: " ", with: "")) {
            return 2
        }
        return 1
    }

    /// Family token not followed by another digit or letter ("A350" matches "A350-941", not "A3500" or "A350X").
    private static func containsFamily(_ upper: String, _ family: String) -> Bool {
        var search = upper.startIndex..<upper.endIndex
        while let r = upper.range(of: family, range: search) {
            let before = r.lowerBound == upper.startIndex ? nil : upper[upper.index(before: r.lowerBound)]
            let after = r.upperBound == upper.endIndex ? nil : upper[r.upperBound]
            let okBefore = before.map { !($0.isLetter || $0.isNumber) } ?? true
            let okAfter = after.map { !($0.isLetter || $0.isNumber) } ?? true
            if okBefore && okAfter { return true }
            search = r.upperBound..<upper.endIndex
        }
        return false
    }

    private static func containsToken(_ haystack: String, _ token: String) -> Bool {
        var search = haystack.startIndex..<haystack.endIndex
        while let r = haystack.range(of: token, range: search) {
            let before = r.lowerBound == haystack.startIndex ? nil : haystack[haystack.index(before: r.lowerBound)]
            let after = r.upperBound == haystack.endIndex ? nil : haystack[r.upperBound]
            func boundary(_ c: Character?) -> Bool { c.map { !($0.isLetter || $0.isNumber || $0 == "-") } ?? true }
            if boundary(before) && boundary(after) { return true }
            search = r.upperBound..<haystack.endIndex
        }
        return false
    }
}

// MARK: - Wikimedia Commons

/// Looks up photos on Wikimedia Commons: first the "<REG> (aircraft)" category, then a file-title search.
/// Sends only the registration. No API key, no account. Every result carries its own licence, which is checked.
public struct WikimediaCommonsPhotoProvider: AircraftPhotoProvider {
    public let name = "Wikimedia Commons"
    let transport: HTTPTransport
    let userAgent: String
    let thumbnailWidth: Int
    /// Waits before retrying when Commons reports it is busy (intermittent on its search backend).
    let busyRetryDelays: [Duration]

    public init(transport: HTTPTransport, userAgent: String = "AviationLive/0.1 (private personal iOS app)", thumbnailWidth: Int = 640,
                busyRetryDelays: [Duration] = [.milliseconds(1500), .seconds(4)]) {
        self.transport = transport; self.userAgent = userAgent; self.thumbnailWidth = thumbnailWidth
        self.busyRetryDelays = busyRetryDelays
    }

    public func photo(registration: String) async throws -> AircraftPhoto? {
        let reg = PhotoMatching.normalize(registration)
        guard reg.count >= 3 else { return nil }
        let byCategory = try await candidates(generator: [
            "generator": "categorymembers", "gcmtitle": "Category:\(reg) (aircraft)", "gcmtype": "file", "gcmlimit": "20"])
        if let best = Self.best(byCategory, registration: reg) { return best }
        let bySearch = try await candidates(generator: [
            "generator": "search", "gsrsearch": "intitle:\"\(reg)\" filetype:bitmap", "gsrnamespace": "6", "gsrlimit": "20"])
        return Self.best(bySearch, registration: reg)
    }

    public func photo(model: String) async throws -> AircraftPhoto? {
        let clean = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 3, clean.count <= 60 else { return nil }
        let words = clean.split(separator: " ")
        guard let token = words.first(where: { $0.contains(where: \.isNumber) }) else { return nil }
        let family = token.split(separator: "-").first.map(String.init) ?? String(token)
        let found = try await candidates(generator: [
            "generator": "search", "gsrsearch": "intitle:\"\(family)\" \(clean) filetype:bitmap",
            "gsrnamespace": "6", "gsrlimit": "30"])
        return Self.bestOfType(found, model: clean)
    }

    /// Best type match: exact variant first, then landscape, then size.
    static func bestOfType(_ candidates: [AircraftPhoto], model: String) -> AircraftPhoto? {
        let scored = candidates.compactMap { p -> (AircraftPhoto, Int)? in
            PhotoMatching.typeScore(title: p.title ?? "", model: model).map { (p, $0) }
        }
        let chosen = scored.max { a, b in
            func key(_ x: (AircraftPhoto, Int)) -> (Int, Int, Int) {
                let w = x.0.width ?? 0, h = x.0.height ?? 0
                let landscape = w > h && h > 0 && Double(w) / Double(h) <= 2.2 ? 1 : 0
                return (x.1, landscape, w * h)
            }
            return key(a) < key(b)
        }
        guard var photo = chosen?.0 else { return nil }
        photo.registration = ""
        photo.similarTypeName = model
        return photo
    }

    func request(_ params: [String: String]) -> URLRequest {
        var c = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        let base = ["action": "query", "format": "json", "formatversion": "2", "prop": "imageinfo",
                    "iiprop": "url|size|mime|extmetadata", "iiurlwidth": String(thumbnailWidth),
                    "iiextmetadatafilter": "LicenseShortName|LicenseUrl|Artist|AttributionRequired"]
        c.queryItems = base.merging(params) { $1 }.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var r = URLRequest(url: c.url!, timeoutInterval: 20)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return r
    }

    func candidates(generator: [String: String]) async throws -> [AircraftPhoto] {
        var delays = busyRetryDelays[...]
        while true {
            do {
                return try await candidatesOnce(generator: generator)
            } catch PhotoProviderError.service(let code) where Self.isBusy(code) && !delays.isEmpty {
                try await Task.sleep(for: delays.removeFirst())
            }
        }
    }

    static func isBusy(_ code: String) -> Bool {
        code.contains("too-busy") || code == "maxlag" || code == "ratelimited"
    }

    func candidatesOnce(generator: [String: String]) async throws -> [AircraftPhoto] {
        let (data, response) = try await transport.send(request(generator))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        // Commons reports problems (e.g. "search too busy") as HTTP 200 with an `error` object. That must fail the
        // lookup (not cached, retried later), never be read as "no photo exists".
        if let failure = try? JSONDecoder().decode(ErrorResponse.self, from: data), let code = failure.error?.code {
            throw PhotoProviderError.service(code)
        }
        return Self.parse(data)
    }

    struct ErrorResponse: Decodable {
        struct Body: Decodable { var code: String? }
        var error: Body?
    }

    // Response parsing (formatversion=2).
    struct Response: Decodable {
        struct Query: Decodable { var pages: [Page]? }
        struct Page: Decodable { var title: String; var imageinfo: [Info]? }
        struct Info: Decodable {
            var thumburl: String?; var url: String?; var descriptionurl: String?
            var width: Int?; var height: Int?; var thumbwidth: Int?; var thumbheight: Int?; var mime: String?
            var extmetadata: [String: Meta]?
        }
        struct Meta: Decodable {
            var value: String?
            init(from decoder: Decoder) throws {
                // `value` is usually a string, occasionally a number or boolean.
                let c = try decoder.container(keyedBy: K.self)
                value = (try? c.decode(String.self, forKey: .value))
                    ?? (try? c.decode(Double.self, forKey: .value)).map { String($0) }
                    ?? (try? c.decode(Bool.self, forKey: .value)).map { String($0) }
            }
            enum K: String, CodingKey { case value }
        }
        var query: Query?
    }

    static func parse(_ data: Data) -> [AircraftPhoto] {
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return (r.query?.pages ?? []).compactMap { page in
            guard let info = page.imageinfo?.first, info.mime == "image/jpeg" || info.mime == "image/png" || info.mime == "image/webp",
                  let src = info.thumburl ?? info.url, let url = URL(string: src), url.scheme == "https" else { return nil }
            let meta = info.extmetadata ?? [:]
            let license = meta["LicenseShortName"]?.value?.trimmingCharacters(in: .whitespaces)
            guard PhotoLicensePolicy.isAcceptable(license), let license else { return nil }
            let title = page.title.hasPrefix("File:") ? String(page.title.dropFirst(5)) : page.title
            return AircraftPhoto(
                registration: "", title: title, imageURL: url,
                pageURL: info.descriptionurl.flatMap(URL.init(string:)).map(httpsURL),
                author: meta["Artist"]?.value.map(plainText).flatMap { $0.isEmpty ? nil : String($0.prefix(80)) },
                licenseName: license,
                licenseURL: meta["LicenseUrl"]?.value.flatMap(URL.init(string:)).map(httpsURL),
                attributionRequired: meta["AttributionRequired"]?.value?.lowercased() != "false",
                source: "Wikimedia Commons",
                width: info.thumbwidth ?? info.width, height: info.thumbheight ?? info.height)
        }
    }

    /// Picks the best candidate whose title names the registration: landscape first, then the largest.
    static func best(_ candidates: [AircraftPhoto], registration: String) -> AircraftPhoto? {
        let matching = candidates.filter { PhotoMatching.titleMatches($0.title ?? "", registration: registration) }
        let chosen = matching.max { a, b in
            func score(_ p: AircraftPhoto) -> (Int, Int) {
                let w = p.width ?? 0, h = p.height ?? 0
                let landscape = w > h && h > 0 && Double(w) / Double(h) <= 2.2 ? 1 : 0
                return (landscape, w * h)
            }
            return score(a) < score(b)
        }
        guard var photo = chosen else { return nil }
        photo.registration = registration
        return photo
    }

    /// Strips HTML tags and entities from Commons' `Artist` field.
    static func plainText(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (e, c) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            s = s.replacingOccurrences(of: e, with: c)
        }
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func httpsURL(_ url: URL) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if c.scheme == nil || c.scheme == "http" { c.scheme = "https" }
        return c.url ?? url
    }
}

// MARK: - Lookup cache

/// Remembers lookups (including "no photo") so each registration is looked up at most once per period.
public actor PhotoLookupCache {
    public enum Entry: Codable, Sendable, Equatable {
        case found(AircraftPhoto)
        case none
    }
    struct Record: Codable { var entry: Entry; var checkedAt: Date }

    public static let foundLifetime: TimeInterval = 30 * 86_400
    public static let noneLifetime: TimeInterval = 7 * 86_400

    private let fileURL: URL?
    private var records: [String: Record]

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = decoded
        } else {
            records = [:]
        }
    }

    /// Cached result, or `nil` when the registration must be looked up (never seen, or expired).
    public func entry(for registration: String, now: Date = .now) -> Entry? {
        guard let r = records[PhotoMatching.normalize(registration)] else { return nil }
        let lifetime = r.entry == .none ? Self.noneLifetime : Self.foundLifetime
        return now.timeIntervalSince(r.checkedAt) <= lifetime ? r.entry : nil
    }

    public func store(_ entry: Entry, for registration: String, now: Date = .now) {
        records[PhotoMatching.normalize(registration)] = Record(entry: entry, checkedAt: now)
        save()
    }

    public func removeAll() {
        records = [:]
        save()
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - Image files

/// Downscaled JPEG files keyed by registration, in a directory the widget extension can read.
public struct PhotoFileStore: Sendable {
    public let directory: URL
    public let maxFiles: Int

    public init(directory: URL, maxFiles: Int = 60) {
        self.directory = directory; self.maxFiles = maxFiles
    }

    public static func key(for registration: String) -> String { PhotoMatching.normalize(registration) }

    /// Key for a type photo, shared by all aircraft of that model ("TYPE-AIRBUSA350-900").
    public static func typeKey(for model: String) -> String { "TYPE-" + PhotoMatching.normalize(model) }

    public func fileURL(for key: String) -> URL { directory.appendingPathComponent("\(key).jpg") }

    public func hasImage(for key: String) -> Bool { FileManager.default.fileExists(atPath: fileURL(for: key).path) }

    /// Downscales (aspect ratio preserved) and stores the image. Returns false if the data is not a decodable image.
    @discardableResult
    public func store(_ data: Data, for key: String, maxPixelSize: Int = 480) -> Bool {
        guard let jpeg = Self.downscaledJPEG(data, maxPixelSize: maxPixelSize) else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard (try? jpeg.write(to: fileURL(for: key), options: .atomic)) != nil else { return false }
        evictIfNeeded()
        return true
    }

    /// Marks a file as recently used so eviction keeps it.
    public func touch(_ key: String) {
        try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: fileURL(for: key).path)
    }

    public func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    public func totalBytes() -> Int {
        files().reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]))?
            .filter { $0.pathExtension == "jpg" } ?? []
    }

    func evictIfNeeded() {
        let all = files()
        guard all.count > maxFiles else { return }
        let sorted = all.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }
        for url in sorted.prefix(all.count - maxFiles) { try? FileManager.default.removeItem(at: url) }
    }

    /// ImageIO thumbnailing: decodes only what is needed and keeps the aspect ratio.
    public static func downscaledJPEG(_ data: Data, maxPixelSize: Int, quality: Double = 0.78) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
