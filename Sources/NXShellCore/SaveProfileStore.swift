import Combine
import Foundation

public struct PlayerProfile: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date
    public var lastUsedAt: Date?

    public init(id: String, name: String, createdAt: Date = Date(), lastUsedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }

    public var isDefault: Bool { id == "default" }
}

public struct SaveSnapshot: Identifiable, Hashable, Sendable {
    public let url: URL
    public let date: Date
    public let reason: String
    public let bytes: Int64

    public var id: String { url.path }
    public var name: String { url.deletingPathExtension().lastPathComponent }
}

private struct ProfileRegistry: Codable {
    var profiles: [PlayerProfile]
    var activeID: String

    static let fresh = ProfileRegistry(
        profiles: [PlayerProfile(id: "default", name: "Player 1")],
        activeID: "default"
    )
}

@MainActor
public final class SaveProfileStore: ObservableObject {
    @Published public private(set) var profiles: [PlayerProfile] = []
    @Published public private(set) var activeID = "default"
    @Published public private(set) var snapshots: [SaveSnapshot] = []
    @Published public var lastError: String?

    public let titleID: String
    public let support: URL
    public let profilesRoot: URL
    private let registryURL: URL

    public init(titleID: String) {
        self.titleID = titleID
        support = AppPaths.gameSupport(titleID)
        profilesRoot = support.appendingPathComponent("profiles", isDirectory: true)
        registryURL = profilesRoot.appendingPathComponent("nxshell-registry.json")
        loadRegistry()
        reloadSnapshots()
    }

    public var activeProfile: PlayerProfile {
        profiles.first { $0.id == activeID } ?? profiles.first ?? PlayerProfile(id: "default", name: "Player 1")
    }

    public var defaultSaveURL: URL { support.appendingPathComponent("save", isDirectory: true) }

    public func saveURL(for profile: PlayerProfile) -> URL {
        if profile.isDefault { return defaultSaveURL }
        return profilesRoot.appendingPathComponent(profile.id, isDirectory: true).appendingPathComponent("save", isDirectory: true)
    }

    public var activeSaveURL: URL { saveURL(for: activeProfile) }

    public func activate(_ id: String) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        activeID = id
        if let index = profiles.firstIndex(where: { $0.id == id }) {
            profiles[index].lastUsedAt = Date()
        }
        saveRegistry()
    }

    public func create(name: String, copyCurrent: Bool) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let id = UUID().uuidString
        let profile = PlayerProfile(id: id, name: clean)
        profiles.append(profile)
        if copyCurrent {
            let destination = saveURL(for: profile).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try Self.copySaveFamily(fromBase: activeSaveURL, into: destination)
        }
        saveRegistry()
    }

    public func rename(_ id: String, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[index].name = clean
        saveRegistry()
    }

    public func delete(_ id: String) throws {
        guard id != "default", let profile = profiles.first(where: { $0.id == id }) else { return }
        let folder = saveURL(for: profile).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        }
        profiles.removeAll { $0.id == id }
        if activeID == id { activeID = "default" }
        saveRegistry()
    }

    public func snapshotSave(reason: String) async throws -> URL? {
        guard FileManager.default.fileExists(atPath: activeSaveURL.path) else { return nil }
        let stamp = Self.stamp(Date())
        let safeReason = reason.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let folder = AppPaths.snapshots.appendingPathComponent(titleID, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".stage-\(UUID().uuidString)", isDirectory: true)
        let target = folder.appendingPathComponent("\(stamp)-\(String(safeReason)).zip")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let base = activeSaveURL
        try await Task.detached(priority: .utility) {
            try Self.copySaveFamily(fromBase: base, into: staging)
        }.value
        let result = try await ChildProcess.run(
            executable: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["-c", "-k", "--sequesterRsrc", staging.path, target.path]
        )
        guard result.exit.succeeded else {
            throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not write the save snapshot: \(result.stderr)"])
        }
        reloadSnapshots()
        pruneSnapshots(keep: 5)
        reloadSnapshots()
        return target
    }

    public func reloadSnapshots() {
        let folder = AppPaths.snapshots.appendingPathComponent(titleID, isDirectory: true)
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        snapshots = urls.filter { $0.pathExtension == "zip" }.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let name = url.deletingPathExtension().lastPathComponent
            let parts = name.split(separator: "-", maxSplits: 2).map(String.init)
            let reason = parts.count > 2 ? parts[2] : "snapshot"
            return SaveSnapshot(
                url: url,
                date: values?.contentModificationDate ?? .distantPast,
                reason: reason,
                bytes: Int64(values?.fileSize ?? 0)
            )
        }.sorted { $0.date > $1.date }
    }

    public func pruneSnapshots(keep: Int) {
        let old = snapshots.dropFirst(max(keep, 1))
        for snapshot in old {
            try? FileManager.default.removeItem(at: snapshot.url)
        }
    }

    private func loadRegistry() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: registryURL),
            let registry = try? decoder.decode(ProfileRegistry.self, from: data),
            !registry.profiles.isEmpty
        {
            profiles = registry.profiles
            activeID = registry.activeID
        } else {
            let fresh = ProfileRegistry.fresh
            profiles = fresh.profiles
            activeID = fresh.activeID
        }
    }

    private func saveRegistry() {
        let registry = ProfileRegistry(profiles: profiles, activeID: activeID)
        do {
            try FileManager.default.createDirectory(at: profilesRoot, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(registry)
            try data.write(to: registryURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Could not save player profiles: \(error.localizedDescription)"
        }
    }

    nonisolated private static func copySaveFamily(fromBase sourceBase: URL, into destinationFolder: URL) throws {
        let fileManager = FileManager.default
        let sourceFolder = sourceBase.deletingLastPathComponent()
        let prefix = sourceBase.lastPathComponent
        try fileManager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let items = (try? fileManager.contentsOfDirectory(at: sourceFolder, includingPropertiesForKeys: nil)) ?? []
        for item in items {
            let name = item.lastPathComponent
            guard name == prefix || name.hasPrefix(prefix + ".") || name.hasPrefix(prefix + "_") else { continue }
            guard !name.contains("backups"), !name.hasSuffix(".lock") else { continue }
            let destination = destinationFolder.appendingPathComponent(name)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: item, to: destination)
        }
    }

    nonisolated private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
