import Foundation

public struct Game: Identifiable, Hashable, Codable, Sendable {
    public var titleID: String
    public var name: String
    public var bundleID: String
    public var version: String
    public var appURL: URL
    public var installedAt: Date
    public var fpsTarget: String?
    public var commit: String?
    public var chain: String?
    public var buildID: String?

    public init(
        titleID: String,
        name: String,
        bundleID: String,
        version: String,
        appURL: URL,
        installedAt: Date = Date(),
        fpsTarget: String? = nil,
        commit: String? = nil,
        chain: String? = nil,
        buildID: String? = nil
    ) {
        self.titleID = titleID
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.appURL = appURL
        self.installedAt = installedAt
        self.fpsTarget = fpsTarget
        self.commit = commit
        self.chain = chain
        self.buildID = buildID
    }

    public var id: String { titleID.isEmpty ? bundleID : titleID }

    public var switchGeneration: Int {
        titleID.hasPrefix("0400") ? 2 : 1
    }

    public var executableURL: URL {
        appURL.appendingPathComponent("Contents/MacOS/nxnative")
    }

    public var launcherSettingsURL: URL {
        appURL.appendingPathComponent("Contents/Resources/dm/launcher.json")
    }

    public var envURL: URL {
        appURL.appendingPathComponent("Contents/Resources/dm/env.txt")
    }

    public var supportURL: URL {
        AppPaths.gameSupport(titleID)
    }

    public var infoPlistURL: URL {
        appURL.appendingPathComponent("Contents/Info.plist")
    }

    public var isNxnativeApp: Bool {
        bundleID.hasPrefix("org.nxnative.") || !titleID.isEmpty
    }
}

public struct PlaytimeRecord: Codable, Equatable, Sendable {
    public var seconds: Double
    public var lastPlayed: Date?
    public var launches: Int

    public init(seconds: Double = 0, lastPlayed: Date? = nil, launches: Int = 0) {
        self.seconds = seconds
        self.lastPlayed = lastPlayed
        self.launches = launches
    }
}

@MainActor
public final class PlaytimeStore: ObservableObject {
    @Published public private(set) var records: [String: PlaytimeRecord]

    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var activeStarts: [String: Date] = [:]

    public init(fileURL: URL = AppPaths.playtimeFile) {
        self.fileURL = fileURL
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder = JSONDecoder()
        do {
            let data = try Data(contentsOf: fileURL)
            records = try decoder.decode([String: PlaytimeRecord].self, from: data)
        } catch {
            records = [:]
        }
    }

    public func record(for titleID: String) -> PlaytimeRecord? {
        records[titleID]
    }

    public func start(titleID: String) {
        activeStarts[titleID] = Date()
    }

    public func finish(titleID: String) {
        guard let start = activeStarts.removeValue(forKey: titleID) else { return }
        let elapsed = max(0, Date().timeIntervalSince(start))
        var record = records[titleID] ?? PlaytimeRecord()
        record.seconds += elapsed
        record.lastPlayed = Date()
        record.launches += 1
        records[titleID] = record
        save()
    }

    public func cancel(titleID: String) {
        activeStarts.removeValue(forKey: titleID)
    }

    public func formattedPlaytime(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "Under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    private func save() {
        guard let data = try? encoder.encode(records) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
