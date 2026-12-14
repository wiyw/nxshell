import Combine
import Foundation

public struct CheatEntry: Identifiable, Equatable, Sendable {
    public let name: String
    public let rawName: String
    public let isMaster: Bool
    public let isOnePass: Bool
    public let codes: [String]
    public let enabled: Bool
    public let section: String?
    public let note: String?

    public var id: String { name }
}

public struct CheatBuild: Identifiable, Equatable, Sendable {
    public let buildID: String
    public let fileURL: URL
    public let entries: [CheatEntry]

    public var id: String { buildID }
    public var fileName: String { fileURL.lastPathComponent }
    public var enabledCount: Int { entries.filter(\.enabled).count }
}

@MainActor
public final class CheatStore: ObservableObject {
    @Published public private(set) var builds: [CheatBuild] = []
    @Published public private(set) var masterDisabled = false
    @Published public private(set) var safeModeWarning = false
    @Published public var lastError: String?

    public let titleID: String
    public let root: URL

    public init(titleID: String) {
        self.titleID = titleID
        root = AppPaths.gameSupport(titleID).appendingPathComponent("cheats", isDirectory: true)
        reload()
    }

    public var enabledTotal: Int {
        builds.reduce(0) { $0 + $1.enabledCount }
    }

    public var hasCheats: Bool { !builds.isEmpty }

    public func reload() {
        let fileManager = FileManager.default
        masterDisabled = fileManager.fileExists(atPath: root.appendingPathComponent(".cheats-off-\(titleID)").path)
        safeModeWarning = fileManager.fileExists(atPath: root.appendingPathComponent(".cheats-running-\(titleID)").path)
        let folders = [
            root,
            root.appendingPathComponent("atmosphere/contents/\(titleID)/cheats", isDirectory: true),
            root.appendingPathComponent("contents/\(titleID)/cheats", isDirectory: true),
        ]
        var seenFiles = Set<String>()
        var files: [URL] = []
        for folder in folders {
            let urls = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for url in urls where url.pathExtension.lowercased() == "txt" {
                guard let buildID = Self.buildID(from: url), seenFiles.insert(buildID).inserted else { continue }
                files.append(url)
            }
        }
        builds = files.compactMap { parse($0) }.sorted { $0.buildID < $1.buildID }
    }

    public func toggle(buildID: String, entryName: String) {
        guard let build = builds.first(where: { $0.buildID == buildID }) else { return }
        var enabled = Set(build.entries.filter { $0.enabled && !$0.isMaster }.map(\.name))
        if enabled.contains(entryName) {
            enabled.remove(entryName)
        } else {
            enabled.insert(entryName)
        }
        let ordered = build.entries.filter { !$0.isMaster && !$0.isOnePass && enabled.contains($0.name) }.map(\.name)
        let enabledURL = root.appendingPathComponent("\(buildID).enabled")
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let text = ordered.isEmpty ? "" : ordered.joined(separator: "\n") + "\n"
            try text.write(to: enabledURL, atomically: true, encoding: .utf8)
            lastError = nil
            reload()
        } catch {
            lastError = "Could not save cheat state: \(error.localizedDescription)"
        }
    }

    public func setMasterDisabled(_ disabled: Bool) {
        let url = root.appendingPathComponent(".cheats-off-\(titleID)")
        do {
            if disabled {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try Data().write(to: url, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            masterDisabled = disabled
            lastError = nil
        } catch {
            lastError = "Could not change the cheat master switch: \(error.localizedDescription)"
        }
    }

    public func installCheatFile(from source: URL) throws {
        guard let buildID = Self.buildID(from: source) else {
            throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "The file name must begin with a 16-digit build ID."])
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let target = root.appendingPathComponent("\(buildID).txt")
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: source, to: target)
        reload()
    }

    nonisolated public static func buildID(from url: URL) -> String? {
        let stem = url.deletingPathExtension().lastPathComponent.uppercased()
        guard stem.count >= 16 else { return nil }
        let prefix = String(stem.prefix(16))
        guard prefix.allSatisfy(\.isHexDigit) else { return nil }
        return prefix
    }

    private func parse(_ url: URL) -> CheatBuild? {
        guard let buildID = Self.buildID(from: url), let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let metadata = readMetadata(beside: url)
        var entries: [CheatEntry] = []
        var currentName: String?
        var currentCodes: [String] = []
        var seen: [String: Int] = [:]
        let enabled = enabledNames(for: buildID)

        func flush() {
            guard let raw = currentName else { return }
            let isMaster = raw.hasPrefix("{") && raw.hasSuffix("}")
            let isOnePass = raw.hasPrefix("!") || raw.hasSuffix("!")
            var base = raw
            if isMaster { base = String(base.dropFirst().dropLast()) }
            if isOnePass { base = base.trimmingCharacters(in: CharacterSet(charactersIn: "!")) }
            let clean = base.trimmingCharacters(in: .whitespaces)
            guard !clean.isEmpty else { return }
            let n = (seen[clean] ?? 0) + 1
            seen[clean] = n
            let key = n == 1 ? clean : "\(clean) #\(n)"
            let meta = metadata[clean]
            entries.append(
                CheatEntry(
                    name: key,
                    rawName: clean,
                    isMaster: isMaster,
                    isOnePass: isOnePass,
                    codes: currentCodes,
                    enabled: isMaster || (!isOnePass && enabled.contains(key)),
                    section: meta?.section,
                    note: meta?.note
                )
            )
            currentName = nil
            currentCodes = []
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") && line.count > 2 {
                flush()
                currentName = String(line.dropFirst().dropLast())
            } else if !line.isEmpty, !line.hasPrefix(";"), !line.hasPrefix("#"), currentName != nil {
                currentCodes.append(line)
            }
        }
        flush()
        return CheatBuild(buildID: buildID, fileURL: url, entries: entries)
    }

    private func enabledNames(for buildID: String) -> Set<String> {
        let url = root.appendingPathComponent("\(buildID).enabled")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Set(text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    private struct Metadata {
        var section: String?
        var note: String?
    }

    private func readMetadata(beside url: URL) -> [String: Metadata] {
        let metaURL = url.deletingPathExtension().appendingPathExtension("meta.tsv")
        guard let text = try? String(contentsOf: metaURL, encoding: .utf8) else { return [:] }
        let rows = text.components(separatedBy: .newlines).filter { !$0.isEmpty }.map { $0.components(separatedBy: "\t") }
        guard let header = rows.first else { return [:] }
        let nameIndex = header.firstIndex(of: "name")
        let sectionIndex = header.firstIndex(of: "section")
        let noteIndex = header.firstIndex(of: "note")
        var result: [String: Metadata] = [:]
        for row in rows.dropFirst() {
            guard let nameIndex, row.indices.contains(nameIndex) else { continue }
            let name = row[nameIndex]
            result[name] = Metadata(
                section: sectionIndex.flatMap { row.indices.contains($0) ? row[$0] : nil },
                note: noteIndex.flatMap { row.indices.contains($0) ? row[$0] : nil }
            )
        }
        return result
    }
}
