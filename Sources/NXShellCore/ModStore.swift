import Combine
import Foundation

public struct ModEntry: Identifiable, Equatable, Sendable {
    public let folder: String
    public let name: String
    public let hasRomfs: Bool
    public let hasExefs: Bool
    public let enabled: Bool

    public var id: String { folder }
    public var canEnable: Bool { hasRomfs }
}

@MainActor
public final class ModStore: ObservableObject {
    @Published public private(set) var mods: [ModEntry] = []
    @Published public var lastError: String?

    public let titleID: String
    public let root: URL
    public let modsDirectory: URL
    public let envURL: URL

    private let orderKey: String

    public init(titleID: String) {
        self.titleID = titleID
        let support = AppPaths.gameSupport(titleID)
        root = support
        modsDirectory = support.appendingPathComponent("mods", isDirectory: true)
        envURL = support.appendingPathComponent("env.txt")
        orderKey = "nxshell.modOrder.\(titleID)"
        reload()
    }

    public var enabledCount: Int { mods.filter(\.enabled).count }

    public func reload() {
        let folders = allFolders()
        let order = orderedFolders(folders)
        let enabledRoots = Set(overlayRoots())
        mods = order.map { folder in
            let folderURL = modsDirectory.appendingPathComponent(folder)
            let hasRomfs = FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("romfs").path)
            let hasExefs = FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("exefs").path)
            return ModEntry(
                folder: folder,
                name: Self.prettyName(folder),
                hasRomfs: hasRomfs,
                hasExefs: hasExefs,
                enabled: enabledRoots.contains(romfsRoot(folder))
            )
        }
    }

    public func toggle(_ folder: String) {
        guard let mod = mods.first(where: { $0.folder == folder }), mod.canEnable else { return }
        var enabled = Set(mods.filter(\.enabled).map(\.folder))
        if enabled.contains(folder) {
            enabled.remove(folder)
        } else {
            enabled.insert(folder)
        }
        save(enabled: enabled)
    }

    public func remove(_ folder: String) throws {
        let url = modsDirectory.appendingPathComponent(folder)
        try FileManager.default.removeItem(at: url)
        reload()
    }

    public func install(from source: URL) throws {
        let name = source.lastPathComponent
        try FileManager.default.createDirectory(at: modsDirectory, withIntermediateDirectories: true)
        let target = modsDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: source, to: target)
        reload()
    }

    private func save(enabled: Set<String>) {
        let all = allFolders()
        let order = orderedFolders(all)
        UserDefaults.standard.set(order, forKey: orderKey)
        var roots = order.filter { folder in
            let base = folder.hasPrefix("00_")
            return base ? !enabled.isEmpty : enabled.contains(folder)
        }.map(romfsRoot)
        let mine = Set(all.map(romfsRoot))
        roots += overlayRoots().filter { !mine.contains($0) }
        var env = (try? EnvFile(url: envURL)) ?? EnvFile()
        env.set("DM_ROMFS_OVERLAY", roots.isEmpty ? nil : roots.joined(separator: ":"))
        do {
            try env.write(to: envURL)
            lastError = nil
            reload()
        } catch {
            lastError = "Could not save mods: \(error.localizedDescription)"
        }
    }

    private func allFolders() -> [String] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: modsDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { url in
            guard !url.lastPathComponent.hasPrefix(".") else { return false }
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDirectory else { return false }
            return FileManager.default.fileExists(atPath: url.appendingPathComponent("romfs").path)
                || FileManager.default.fileExists(atPath: url.appendingPathComponent("exefs").path)
        }.map(\.lastPathComponent).sorted()
    }

    private func orderedFolders(_ all: [String]) -> [String] {
        let envFolders = overlayRoots().compactMap { root in all.first { romfsRoot($0) == root } }
        let kept = (UserDefaults.standard.stringArray(forKey: orderKey) ?? []).filter(all.contains)
        var order = kept.isEmpty ? envFolders : kept
        for folder in all where !order.contains(folder) { order.append(folder) }
        let base = order.filter { $0.hasPrefix("00_") }
        return base + order.filter { !$0.hasPrefix("00_") }
    }

    private func overlayRoots() -> [String] {
        let env = (try? EnvFile(url: envURL)) ?? EnvFile()
        guard let line = env.value(for: "DM_ROMFS_OVERLAY") else { return [] }
        return line.split(separator: ":").map(String.init).filter { !$0.isEmpty }
    }

    private func romfsRoot(_ folder: String) -> String {
        modsDirectory.appendingPathComponent(folder).appendingPathComponent("romfs").path
    }

    nonisolated public static func prettyName(_ folder: String) -> String {
        var text = folder
        if let range = text.range(of: #"^\d+[a-z]?_"#, options: .regularExpression) {
            text.removeSubrange(range)
        }
        text = text.replacingOccurrences(of: "_", with: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
