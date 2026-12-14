import Combine
import Foundation

@MainActor
public final class LibraryStore: ObservableObject {
    @Published public private(set) var games: [Game] = []
    @Published public private(set) var scanning = false
    @Published public var lastError: String?

    public let settings: SettingsStore
    public let playtime: PlaytimeStore
    public let metadata: MetadataService

    public init(settings: SettingsStore, playtime: PlaytimeStore, metadata: MetadataService) {
        self.settings = settings
        self.playtime = playtime
        self.metadata = metadata
    }

    public func game(for titleID: String) -> Game? {
        games.first { $0.id == titleID }
    }

    public func scan() async {
        scanning = true
        defer { scanning = false }
        let folder = settings.value.libraryURL
        let found = await Task.detached(priority: .utility) {
            Self.scanLibrary(folder)
        }.value
        var unique: [String: Game] = [:]
        for game in found {
            if let existing = unique[game.id] {
                let existingDate = (try? existing.appURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let newDate = (try? game.appURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if newDate > existingDate { unique[game.id] = game }
            } else {
                unique[game.id] = game
            }
        }
        let sorted = unique.values.sorted { lhs, rhs in
            let left = playtime.record(for: lhs.id)?.lastPlayed ?? .distantPast
            let right = playtime.record(for: rhs.id)?.lastPlayed ?? .distantPast
            if left != right { return left > right }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        games = sorted
        metadata.loadCached(for: sorted.map(\.titleID))
    }

    @discardableResult
    public func importApp(_ source: URL) throws -> Game? {
        let library = settings.value.libraryURL
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let sourcePath = source.standardizedFileURL.path + "/"
        let libraryPath = library.standardizedFileURL.path + "/"
        if sourcePath.hasPrefix(libraryPath) {
            return nil
        }
        let destination = library.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return nil
    }

    public func appIconURL(for game: Game) -> URL {
        game.appURL
    }

    nonisolated private static func scanLibrary(_ folder: URL) -> [Game] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var games: [Game] = []
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "app" else { continue }
            enumerator.skipDescendants()
            if let game = readGame(url) { games.append(game) }
        }
        return games
    }

    nonisolated private static func readGame(_ appURL: URL) -> Game? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        let bundleID = plist["CFBundleIdentifier"] as? String ?? ""
        let executable = plist["CFBundleExecutable"] as? String ?? "nxnative"
        let hasExecutable = FileManager.default.isExecutableFile(atPath: appURL.appendingPathComponent("Contents/MacOS/\(executable)").path)
        guard hasExecutable || bundleID.hasPrefix("org.nxnative.") else { return nil }

        let titleID = titleID(plist: plist, bundleID: bundleID, appURL: appURL)
        let name = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let version = plist["CFBundleShortVersionString"] as? String ?? ""
        let installed = (try? appURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
        let launcherURL = appURL.appendingPathComponent("Contents/Resources/dm/launcher.json")
        let launcher = LauncherSettings.read(launcherURL)
        let fps = launcher?["DM_FPS_TARGET"].map { setting -> String in
            if let saved = SavedChoices.string("launcher.DM_FPS_TARGET", domain: bundleID), setting.accepts(saved) {
                return saved
            }
            return setting.defaultValue
        }
        return Game(
            titleID: titleID,
            name: name,
            bundleID: bundleID,
            version: version,
            appURL: appURL,
            installedAt: installed,
            fpsTarget: fps,
            commit: plist["DMCommit"] as? String,
            chain: plist["DMChain"] as? String,
            buildID: plist["DMBuildID"] as? String
        )
    }

    nonisolated private static func titleID(plist: [String: Any], bundleID: String, appURL: URL) -> String {
        if let raw = plist["DMTitleID"] as? String {
            let clean = raw.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
        }
        if bundleID.lowercased().hasPrefix("org.nxnative.") {
            let suffix = bundleID.dropFirst("org.nxnative.".count).uppercased()
            if suffix.count == 16, suffix.allSatisfy(\.isHexDigit) { return suffix }
        }
        let names = [appURL.deletingPathExtension().lastPathComponent, plist["CFBundleName"] as? String ?? ""]
        for name in names {
            var run = ""
            for character in name.uppercased() {
                if character.isHexDigit {
                    run.append(character)
                    if run.count == 16 { return run }
                } else {
                    run.removeAll(keepingCapacity: true)
                }
            }
        }
        return bundleID
    }
}
