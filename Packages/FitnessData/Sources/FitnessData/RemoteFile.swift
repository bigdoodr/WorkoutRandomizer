import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A hosted JSON file with a format version and a revision.
public protocol VersionedFile: Decodable, Sendable {
    /// The newest format this file uses.
    var format: Int { get }
    /// The oldest format an app must understand to read the file. An app that knows an older
    /// format skips the file instead of half-reading it.
    var minFormat: Int { get }
    /// Changes whenever the file changes. Compared in natural order ("2026-12-13.10" is newer
    /// than "2026-12-13.9").
    var revision: String { get }
}

/// What a download returns.
public enum FetchResponse: Sendable, Equatable {
    case data(Data, etag: String?)
    case notModified
}

/// The network call, injectable so tests (and Linux) don't need the network.
public protocol HTTPFetching: Sendable {
    func fetch(_ url: URL, ifNoneMatch etag: String?) async throws -> FetchResponse
}

public struct HTTPStatusError: Error, Equatable, Sendable {
    public let status: Int
}

/// The default fetcher: one GET with `If-None-Match`, ignoring the system's HTTP cache so the
/// ETag decides.
public struct URLSessionFetcher: HTTPFetching {
    public init() {}

    public func fetch(_ url: URL, ifNoneMatch etag: String?) async throws -> FetchResponse {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 304 { return .notModified }
        guard (200..<300).contains(status) else { throw HTTPStatusError(status: status) }
        return .data(data, etag: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
    }
}

/// Where a loaded file came from.
public enum FileOrigin: String, Sendable, Equatable {
    /// The copy shipped inside the app.
    case bundled
    /// A copy downloaded earlier.
    case cache
}

/// What `RemoteFile.refresh` did.
public enum RefreshOutcome<File: VersionedFile>: Sendable {
    /// Checked too recently; nothing was downloaded.
    case skipped
    /// The server's copy is the one already cached.
    case unchanged
    /// A newer copy was downloaded, cached and is returned.
    case updated(File)
    /// The download was readable but not usable (too new a format, or not newer than the
    /// bundled copy). Nothing was cached.
    case ignored(reason: String)
    case failed(Error)
}

/// One hosted file: the copy in the app bundle, a cached download, and the refresh rules.
///
/// - `loadLocal()` is synchronous, so an app can show data on its first frame. It picks the
///   cached download or the bundled copy, whichever has the newer revision, so a new app build
///   with a newer bundled file beats an old download.
/// - `refresh()` checks the server at most once per `minimumInterval` (unless forced), with the
///   cached ETag, and caches a new copy only when it decodes and its `minFormat` is supported.
public struct RemoteFile<File: VersionedFile>: Sendable {
    public let remoteURL: URL
    public let supportedFormat: Int
    public let minimumInterval: TimeInterval
    let fileName: String
    let cacheDirectory: URL
    let bundledData: @Sendable () -> Data?
    let fetcher: HTTPFetching
    let now: @Sendable () -> Date

    /// - Parameters:
    ///   - fileName: the file's name under `baseURL`, such as `exercises.json`.
    ///   - baseURL: usually `FitnessSource.baseURL()`.
    ///   - supportedFormat: the newest format this app build understands.
    ///   - bundledData: the copy shipped in the app, e.g. `{ Bundle.main.url(...).flatMap { try? Data(contentsOf: $0) } }`.
    ///   - cachesDirectory: the app's Caches folder. A subfolder per base address is used.
    public init(
        fileName: String,
        baseURL: URL = FitnessSource.baseURL(),
        supportedFormat: Int = 1,
        bundledData: @escaping @Sendable () -> Data?,
        cachesDirectory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0],
        minimumInterval: TimeInterval = 24 * 60 * 60,
        fetcher: HTTPFetching = URLSessionFetcher(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.fileName = fileName
        self.remoteURL = baseURL.appendingPathComponent(fileName)
        self.supportedFormat = supportedFormat
        self.bundledData = bundledData
        self.cacheDirectory = cachesDirectory
            .appendingPathComponent("FitnessData", isDirectory: true)
            .appendingPathComponent(FitnessSource.cacheFolderName(for: baseURL), isDirectory: true)
        self.minimumInterval = minimumInterval
        self.fetcher = fetcher
        self.now = now
    }

    var cacheURL: URL { cacheDirectory.appendingPathComponent(fileName) }
    var metaURL: URL { cacheDirectory.appendingPathComponent(fileName + ".meta.json") }

    struct Meta: Codable, Equatable {
        var etag: String?
        var lastChecked: Date?
    }

    /// Decodes `data` if it's a file this build can read.
    public func decode(_ data: Data) -> File? {
        guard let file = try? JSONDecoder().decode(File.self, from: data),
              file.minFormat <= supportedFormat else { return nil }
        return file
    }

    /// The bundled copy, if it decodes.
    public func loadBundled() -> File? {
        bundledData().flatMap(decode)
    }

    /// The best copy on the device: the cache or the bundle, whichever is newer.
    public func loadLocal() -> (file: File, origin: FileOrigin)? {
        let bundled = loadBundled()
        let cached = (try? Data(contentsOf: cacheURL)).flatMap(decode)
        switch (cached, bundled) {
        case let (c?, b?):
            return Revision.compare(c.revision, b.revision) == .orderedAscending ? (b, .bundled) : (c, .cache)
        case let (c?, nil): return (c, .cache)
        case let (nil, b?): return (b, .bundled)
        default: return nil
        }
    }

    /// True when `refresh(force: false)` would hit the network now.
    public var isDue: Bool {
        guard let last = readMeta().lastChecked else { return true }
        return now().timeIntervalSince(last) >= minimumInterval
    }

    /// Checks the server for a newer copy.
    public func refresh(force: Bool = false) async -> RefreshOutcome<File> {
        if !force && !isDue { return .skipped }
        var meta = readMeta()
        // Only send the ETag when the cached copy it belongs to is still there and readable.
        let haveCache = (try? Data(contentsOf: cacheURL)).flatMap(decode) != nil
        do {
            let response = try await fetcher.fetch(remoteURL, ifNoneMatch: haveCache ? meta.etag : nil)
            meta.lastChecked = now()
            switch response {
            case .notModified:
                writeMeta(meta)
                return .unchanged
            case let .data(data, etag):
                guard let file = decode(data) else {
                    writeMeta(meta)
                    return .ignored(reason: "the download isn't a file this version can read")
                }
                if let bundled = loadBundled(),
                   Revision.compare(file.revision, bundled.revision) == .orderedAscending {
                    writeMeta(meta)
                    return .ignored(reason: "the download is older than the copy in the app")
                }
                try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
                try data.write(to: cacheURL, options: .atomic)
                meta.etag = etag
                writeMeta(meta)
                return .updated(file)
            }
        } catch {
            return .failed(error)
        }
    }

    /// Deletes the cached copy and its ETag, so the bundled copy is used until the next refresh.
    public func clearCache() {
        try? FileManager.default.removeItem(at: cacheURL)
        try? FileManager.default.removeItem(at: metaURL)
    }

    func readMeta() -> Meta {
        guard let data = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return Meta() }
        return meta
    }

    func writeMeta(_ meta: Meta) {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(meta) {
            try? data.write(to: metaURL, options: .atomic)
        }
    }
}

/// Natural-order comparison of revision strings: runs of digits compare as numbers.
public enum Revision {
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = chunks(a), y = chunks(b)
        for (p, q) in zip(x, y) where p != q {
            switch (Int(p), Int(q)) {
            case let (m?, n?): return m < n ? .orderedAscending : .orderedDescending
            default: return p < q ? .orderedAscending : .orderedDescending
            }
        }
        return x.count == y.count ? .orderedSame : (x.count < y.count ? .orderedAscending : .orderedDescending)
    }

    static func chunks(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var inDigits: Bool?
        for ch in s {
            let digit = ch.isASCII && ch.isNumber
            if inDigits != nil && inDigits != digit {
                out.append(current)
                current = ""
            }
            current.append(ch)
            inDigits = digit
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// Decodes an array, dropping elements that don't decode, so one bad entry in a hosted file
/// doesn't hide the rest.
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                out.append(element)
            } else {
                _ = try container.decode(Skip.self)
            }
        }
        elements = out
    }

    /// Accepts any JSON value, so the container moves past an element that didn't decode.
    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }
}
