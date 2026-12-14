import Combine
import Darwin
import Foundation

public struct CrashReport: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let titleID: String
    public let gameName: String
    public let date: Date
    public let exit: ProcessExit
    public let summary: String
    public let logURL: URL?
    public let previousLogURL: URL?
    public let sessionLogURL: URL?
    public let eventsURL: URL?
    public let envURL: URL?
    public let ipsURLs: [URL]
    public let cheatSafeMode: Bool
    public let commit: String?
    public let chain: String?

    public var hasCrashFiles: Bool {
        !ipsURLs.isEmpty || logURL != nil || sessionLogURL != nil
    }
}

@MainActor
public final class DiagnosticsService: ObservableObject {
    @Published public private(set) var pendingReport: CrashReport?
    @Published public private(set) var lastBundle: URL?
    @Published public var lastError: String?

    public init() {
        reloadPending()
    }

    public func reloadPending() {
        if pendingReport == nil, let url = newestBundle() {
            lastBundle = url
        }
    }

    public func handle(game: Game, exit: ProcessExit, session: RunningGameSession) async {
        guard exit.code != 0, exit.code != 130, exit.code != 143 else { return }
        let titleSupport = AppPaths.gameSupport(game.titleID)
        let log = homeLog(game).appendingPathComponent("\(game.titleID).log")
        let previous = homeLog(game).appendingPathComponent("\(game.titleID).prev.log")
        let env = titleSupport.appendingPathComponent("env.txt")
        let safeMode = FileManager.default.fileExists(atPath: titleSupport.appendingPathComponent("cheats/.cheats-running-\(game.titleID)").path)
        let ips = await Task.detached(priority: .utility) {
            Self.findIPSReports(titleID: game.titleID, bundleID: game.bundleID, name: game.name, after: session.startedAt.addingTimeInterval(-120))
        }.value
        let tail = await Task.detached(priority: .utility) {
            Self.tailText(log, maxLines: 24)
        }.value
        let eventsOutcome = Self.sessionOutcome(session.eventsURL)
        let summary = eventsOutcome ?? (tail.isEmpty ? exit.summary : tail)
        pendingReport = CrashReport(
            id: UUID(),
            titleID: game.titleID,
            gameName: game.name,
            date: Date(),
            exit: exit,
            summary: summary,
            logURL: FileManager.default.fileExists(atPath: log.path) ? log : nil,
            previousLogURL: FileManager.default.fileExists(atPath: previous.path) ? previous : nil,
            sessionLogURL: FileManager.default.fileExists(atPath: session.logURL.path) ? session.logURL : nil,
            eventsURL: FileManager.default.fileExists(atPath: session.eventsURL.path) ? session.eventsURL : nil,
            envURL: FileManager.default.fileExists(atPath: env.path) ? env : nil,
            ipsURLs: ips,
            cheatSafeMode: safeMode,
            commit: game.commit,
            chain: game.chain
        )
    }

    public func dismiss() {
        pendingReport = nil
    }

    public func export(_ report: CrashReport) async throws -> URL {
        let stamp = Self.stamp(report.date)
        let staging = AppPaths.diagnostics.appendingPathComponent(".stage-\(UUID().uuidString)", isDirectory: true)
        let target = AppPaths.diagnostics.appendingPathComponent("nxshell-\(report.titleID)-\(stamp).zip")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        var readme = """
        nxshell issue bundle
        Game: \(report.gameName)
        Title ID: \(report.titleID)
        Exit: \(report.exit.summary)
        Date: \(report.date.formatted())
        nxnative commit: \(report.commit ?? "unknown")
        shader chain: \(report.chain ?? "unknown")
        Cheats safe mode flag: \(report.cheatSafeMode ? "present (the previous cheat run did not exit cleanly)" : "absent")

        Summary:
        \(report.summary)

        What is included:
        - env.txt, the game log and its previous log, this launcher's session log
        - the nxnative session events, if the game wrote any
        - matching macOS crash reports (.ips)
        - system.txt, with the macOS and nxshell versions

        Nothing was uploaded. Review the files before attaching this zip to an issue.
        """
        var budget = 18_000_000
        func add(_ source: URL?, named name: String, cap: Int, fromEnd: Bool = false) {
            guard let source, budget > 0 else { return }
            let limit = min(cap, budget)
            if let written = try? Self.copy(source, to: staging.appendingPathComponent(name), maxBytes: limit, fromEnd: fromEnd) {
                budget -= written
            }
        }
        add(report.envURL, named: "env.txt", cap: 512_000)
        add(report.logURL, named: "log.txt", cap: 2_000_000, fromEnd: true)
        add(report.previousLogURL, named: "log.prev.txt", cap: 1_000_000, fromEnd: true)
        add(report.sessionLogURL, named: "nxshell-session.log", cap: 1_000_000, fromEnd: true)
        add(report.eventsURL, named: "events.jsonl", cap: 1_000_000, fromEnd: true)
        for (index, ips) in report.ipsURLs.enumerated() {
            add(ips, named: "crash-\(index + 1).ips", cap: 5_000_000)
        }
        let system = """
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        nxshell: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")
        Architecture: \(ProcessInfo.processInfo.machineHardwareName ?? "unknown")
        """
        try system.write(to: staging.appendingPathComponent("system.txt"), atomically: true, encoding: .utf8)
        let runtime = """
        Title ID: \(report.titleID)
        DMCommit: \(report.commit ?? "unknown")
        DMChain: \(report.chain ?? "unknown")
        Exit: \(report.exit.summary)
        """
        try runtime.write(to: staging.appendingPathComponent("nxnative-runtime.txt"), atomically: true, encoding: .utf8)
        readme += "\n\nBundle content budget used: \(18_000_000 - budget) bytes."
        try readme.write(to: staging.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)

        let result = try await ChildProcess.run(
            executable: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["-c", "-k", "--sequesterRsrc", staging.path, target.path]
        )
        guard result.exit.succeeded else {
            throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create the issue bundle: \(result.stderr)"])
        }
        lastBundle = target
        return target
    }

    private func homeLog(_ game: Game) -> URL {
        AppPaths.home.appendingPathComponent("Library/Logs/nxnative", isDirectory: true)
    }

    private func newestBundle() -> URL? {
        let urls = (try? FileManager.default.contentsOfDirectory(at: AppPaths.diagnostics, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension == "zip" }.max { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
    }

    nonisolated private static func findIPSReports(titleID: String, bundleID: String, name: String, after date: Date) -> [URL] {
        let folders = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true),
            URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true),
        ]
        var found: [(URL, Date)] = []
        let needles = [titleID, bundleID, name, "nxnative"].filter { !$0.isEmpty }.map { $0.lowercased() }
        for folder in folders {
            let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            for url in urls where url.pathExtension == "ips" {
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let modified = values?.contentModificationDate ?? .distantPast
                guard modified >= date, (values?.fileSize ?? 0) < 50_000_000 else { continue }
                let head = readHead(url, maxBytes: 96_000).lowercased()
                if needles.contains(where: { head.contains($0) }) {
                    found.append((url, modified))
                }
            }
        }
        return found.sorted { $0.1 > $1.1 }.prefix(4).map(\.0)
    }

    nonisolated private static func readHead(_ url: URL, maxBytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: maxBytes)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    nonisolated private static func tailText(_ url: URL, maxLines: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let maxBytes: UInt64 = 512_000
        let start = size > maxBytes ? size - maxBytes : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        let lines = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines).filter { !$0.isEmpty }
        return lines.suffix(maxLines).joined(separator: "\n")
    }

    nonisolated private static func copy(_ source: URL, to destination: URL, maxBytes: Int, fromEnd: Bool) throws -> Int {
        let data: Data
        if fromEnd {
            guard let handle = try? FileHandle(forReadingFrom: source) else { return 0 }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
            try handle.seek(toOffset: start)
            data = (try? handle.readToEnd()) ?? Data()
        } else {
            let handle = try FileHandle(forReadingFrom: source)
            defer { try? handle.close() }
            data = (try handle.read(upToCount: maxBytes)) ?? Data()
        }
        guard !data.isEmpty else { return 0 }
        try data.write(to: destination, options: .atomic)
        return data.count
    }

    nonisolated private static func sessionOutcome(_ url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: .newlines).filter { $0.contains(#""ev":"end""#) || $0.contains(#""ev": "end""#) }
        return lines.last.map { "Session ended: \($0)" }
    }

    nonisolated private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}

private extension ProcessInfo {
    var machineHardwareName: String? {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            let chars = bytes.prefix { $0 != 0 }.map { Character(UnicodeScalar($0)) }
            return String(chars)
        }
    }
}
