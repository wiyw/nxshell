import Combine
import Foundation

public struct GameMetadata: Codable, Equatable, Sendable {
    public var titleID: String
    public var name: String?
    public var publisher: String?
    public var summary: String?
    public var bannerURL: URL?
    public var coverURL: URL?
    public var screenshotURLs: [URL]
    public var fetchedAt: Date

    public init(
        titleID: String,
        name: String? = nil,
        publisher: String? = nil,
        summary: String? = nil,
        bannerURL: URL? = nil,
        coverURL: URL? = nil,
        screenshotURLs: [URL] = [],
        fetchedAt: Date = Date()
    ) {
        self.titleID = titleID
        self.name = name
        self.publisher = publisher
        self.summary = summary
        self.bannerURL = bannerURL
        self.coverURL = coverURL
        self.screenshotURLs = screenshotURLs
        self.fetchedAt = fetchedAt
    }
}

public enum MetadataArtwork: String, Sendable {
    case banner
    case cover
}

@MainActor
public final class MetadataService: ObservableObject {
    @Published public private(set) var records: [String: GameMetadata] = [:]
    @Published public private(set) var syncing = false
    @Published public var lastError: String?

    private let settings: SettingsStore
    private let root: URL
    private let titleDBCache: URL
    private let session: URLSession

    private static let titleDBURL = URL(string: "https://raw.githubusercontent.com/blawar/titledb/master/US.en.json")
    private static let retryInterval: TimeInterval = 60 * 60 * 24 * 7

    public init(settings: SettingsStore, root: URL = AppPaths.metadata) {
        self.settings = settings
        self.root = root
        titleDBCache = root.appendingPathComponent("titledb-US.en.json")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        configuration.httpAdditionalHeaders = ["Accept-Language": "en-US,en;q=0.9"]
        session = URLSession(configuration: configuration)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    public func metadata(for titleID: String) -> GameMetadata? {
        records[titleID.uppercased()]
    }

    public func loadCached(for titleIDs: [String]) {
        for raw in titleIDs {
            let id = raw.uppercased()
            guard !id.isEmpty, records[id] == nil else { continue }
            let file = folder(id).appendingPathComponent("metadata.json")
            guard let data = try? Data(contentsOf: file),
                let record = try? JSONDecoder().decode(GameMetadata.self, from: data)
            else { continue }
            records[id] = record
        }
    }

    public func sync(games: [Game], force: Bool = false) async {
        guard settings.value.onlineMetadata, !syncing else { return }
        let ids = Set(games.map(\.titleID).map { $0.uppercased() }.filter { !$0.isEmpty })
        guard !ids.isEmpty else { return }
        loadCached(for: Array(ids))
        let now = Date()
        let targets = ids.filter { id in
            if force { return true }
            guard let record = records[id] else { return true }
            let hasAnything = record.name != nil || record.bannerURL != nil || record.coverURL != nil
            return !hasAnything && now.timeIntervalSince(record.fetchedAt) > Self.retryInterval
        }
        guard !targets.isEmpty else { return }
        syncing = true
        defer { syncing = false }
        do {
            let data = try await titleDBData()
            let matched = await Task.detached(priority: .utility) {
                Self.filter(data, ids: targets)
            }.value
            for id in targets {
                let record = matched[id] ?? GameMetadata(titleID: id)
                records[id] = record
                save(record)
                await fetchImages(for: record)
            }
            lastError = nil
        } catch {
            lastError = "Metadata update failed: \(error.localizedDescription)"
        }
    }

    public func artworkURL(for titleID: String, kind: MetadataArtwork) -> URL? {
        let folder = folder(titleID.uppercased())
        let overrideNames: [String]
        switch kind {
        case .banner: overrideNames = ["banner.png", "banner.jpg", "banner.jpeg", "banner.heic"]
        case .cover: overrideNames = ["cover.png", "cover.jpg", "cover.jpeg", "cover.heic"]
        }
        for name in overrideNames {
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        let download = folder.appendingPathComponent(kind == .banner ? "banner-download.img" : "cover-download.img")
        return FileManager.default.fileExists(atPath: download.path) ? download : nil
    }

    public func folder(_ titleID: String) -> URL {
        root.appendingPathComponent(titleID.uppercased(), isDirectory: true)
    }

    private func titleDBData() async throws -> Data {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: titleDBCache.path),
            let attributes = try? fileManager.attributesOfItem(atPath: titleDBCache.path),
            let modified = attributes[.modificationDate] as? Date,
            Date().timeIntervalSince(modified) < 60 * 60 * 24,
            let data = try? Data(contentsOf: titleDBCache)
        {
            return data
        }
        guard let url = Self.titleDBURL else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        try? data.write(to: titleDBCache, options: .atomic)
        return data
    }

    private func fetchImages(for record: GameMetadata) async {
        if let bannerURL = record.bannerURL {
            await download(bannerURL, to: folder(record.titleID).appendingPathComponent("banner-download.img"))
        }
        if let coverURL = record.coverURL {
            await download(coverURL, to: folder(record.titleID).appendingPathComponent("cover-download.img"))
        }
    }

    private func download(_ url: URL, to destination: URL) async {
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return }
            guard data.count > 256 else { return }
            try data.write(to: destination, options: .atomic)
        } catch {
            lastError = "Artwork download failed: \(error.localizedDescription)"
        }
    }

    private func save(_ record: GameMetadata) {
        let folder = folder(record.titleID)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(record)
            try data.write(to: folder.appendingPathComponent("metadata.json"), options: .atomic)
        } catch {
            lastError = "Could not cache metadata: \(error.localizedDescription)"
        }
    }

    nonisolated private static func filter(_ data: Data, ids: Set<String>) -> [String: GameMetadata] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var result: [String: GameMetadata] = [:]
        for (_, value) in root {
            guard let entry = value as? [String: Any],
                let rawID = entry["id"] as? String
            else { continue }
            let id = rawID.uppercased()
            guard ids.contains(id) else { continue }
            let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let publisher = (entry["publisher"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = (entry["description"] as? String)?
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let banner = (entry["bannerUrl"] as? String).flatMap(URL.init(string:))
            let cover = (entry["iconUrl"] as? String ?? entry["coverUrl"] as? String).flatMap(URL.init(string:))
            let screenshots = ((entry["screenshots"] as? [String]) ?? []).compactMap(URL.init(string:))
            let candidate = GameMetadata(
                titleID: id,
                name: name?.isEmpty == false ? name : nil,
                publisher: publisher?.isEmpty == false ? publisher : nil,
                summary: summary?.isEmpty == false ? summary : nil,
                bannerURL: banner,
                coverURL: cover,
                screenshotURLs: screenshots
            )
            if let existing = result[id] {
                let oldScore = (existing.bannerURL == nil ? 0 : 2) + (existing.name == nil ? 0 : 1)
                let newScore = (candidate.bannerURL == nil ? 0 : 2) + (candidate.name == nil ? 0 : 1)
                if newScore > oldScore { result[id] = candidate }
            } else {
                result[id] = candidate
            }
        }
        return result
    }
}
