import Combine
import Foundation

public enum BuildState: String, Codable, Sendable {
    case queued
    case checking
    case running
    case importing
    case succeeded
    case failed
    case cancelled

    public var isActive: Bool {
        self == .checking || self == .running || self == .importing
    }

    public var title: String {
        switch self {
        case .queued: "Queued"
        case .checking: "Checking"
        case .running: "Building"
        case .importing: "Importing"
        case .succeeded: "Built"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }
}

public struct BuildInput: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case nup
        case dump
    }

    public let id: UUID
    public var url: URL
    public var kind: Kind
    public var titleIDHint: String
    public var addedAt: Date

    public init(url: URL, kind: Kind, titleIDHint: String, id: UUID = UUID(), addedAt: Date = Date()) {
        self.id = id
        self.url = url
        self.kind = kind
        self.titleIDHint = titleIDHint
        self.addedAt = addedAt
    }
}

public struct BuildJob: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var input: BuildInput
    public var titleID: String
    public var gameName: String?
    public var state: BuildState
    public var progress: BuildProgress?
    public var log: [String]
    public var warnings: [String]
    public var outputURL: URL?
    public var errorMessage: String?
    public var startedAt: Date?
    public var finishedAt: Date?
    public var cancelRequested: Bool

    public init(input: BuildInput, id: UUID = UUID()) {
        self.id = id
        self.input = input
        titleID = input.titleIDHint
        state = .queued
        log = []
        warnings = []
        cancelRequested = false
    }

    public var displayName: String {
        gameName ?? input.url.deletingPathExtension().lastPathComponent
    }
}

public struct PreflightCheck: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable {
        case pass
        case warn
        case fail
    }

    public let id: String
    public let title: String
    public let status: Status
    public let detail: String
}

public struct PreflightReport: Equatable, Sendable {
    public let checks: [PreflightCheck]
    public var canBuild: Bool { !checks.contains { $0.status == .fail } }
}

public struct NXNativeUpdate: Equatable, Sendable {
    public let oldCommit: String
    public let newCommit: String
    public let changedFiles: [String]
    public let shaderChainChanged: Bool

    public var changed: Bool { oldCommit != newCommit }
    public var shortOld: String { String(oldCommit.prefix(8)) }
    public var shortNew: String { String(newCommit.prefix(8)) }
}

public struct BuildEnvironmentStatus: Equatable, Sendable {
    public let commit: String?
    public let updated: Bool
    public let toolsInstalled: Bool
    public let pythonPath: String
    public let warning: String?
    public let summary: String
}

private struct BuildHistoryEntry: Codable, Sendable {
    var titleID: String
    var inputPath: String
    var outputPath: String
    var date: Date
}

private enum BuildEvent: Sendable {
    case stdout(String)
    case stderr(String)
    case exit(ProcessExit)
}

@MainActor
public final class BuildManager: ObservableObject {
    @Published public private(set) var jobs: [BuildJob] = []
    @Published public private(set) var activeJobID: UUID?
    @Published public private(set) var lastPreflight: PreflightReport?
    @Published public private(set) var rebuildSuggestions: [BuildInput] = []
    @Published public private(set) var lastUpdate: NXNativeUpdate?
    @Published public private(set) var lastEnvironment: BuildEnvironmentStatus?
    @Published public private(set) var environmentBusy = false
    @Published public private(set) var environmentMessage: String?
    @Published public private(set) var watcherRunning = false
    @Published public var notice: String?

    public var onAppBuilt: (@MainActor (URL) -> Void)?

    private let settings: SettingsStore
    private let sleepLock: SleepLock
    private var activeProcess: ChildProcess?
    private var activeTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var environmentTask: Task<Result<BuildEnvironmentStatus, Error>, Never>?
    private var resolvedBasePython = "python3"
    private var history: [BuildHistoryEntry]
    private let historyURL: URL

    public init(settings: SettingsStore, sleepLock: SleepLock, historyURL: URL = AppPaths.support.appendingPathComponent("build-history.json")) {
        self.settings = settings
        self.sleepLock = sleepLock
        self.historyURL = historyURL
        if let data = try? Data(contentsOf: historyURL),
            let entries = try? JSONDecoder().decode([BuildHistoryEntry].self, from: data)
        {
            history = entries
        } else {
            history = []
        }
    }

    deinit {
        watchTask?.cancel()
    }

    nonisolated public static var venvURL: URL {
        AppPaths.support.appendingPathComponent("venv", isDirectory: true)
    }

    nonisolated public static var venvPython: URL {
        venvURL.appendingPathComponent("bin/python3")
    }

    public var activeJob: BuildJob? {
        guard let activeJobID else { return nil }
        return jobs.first { $0.id == activeJobID }
    }

    public var queuedCount: Int {
        jobs.filter { $0.state == .queued }.count
    }

    public var activePosition: Int? {
        guard let activeJobID, let index = jobs.firstIndex(where: { $0.id == activeJobID }) else { return nil }
        let queuedBefore = jobs[..<index].filter { $0.state == .queued }.count
        return queuedBefore + 1
    }

    public var activeTotal: Int {
        queuedCount + (activeJobID == nil ? 0 : 1)
    }

    @discardableResult
    public func enqueue(_ urls: [URL]) -> [UUID] {
        var added: [UUID] = []
        for url in urls {
            guard let input = Self.makeInput(url) else { continue }
            let duplicate = jobs.contains {
                $0.input.url.standardizedFileURL == input.url.standardizedFileURL && ($0.state == .queued || $0.state.isActive)
            }
            guard !duplicate else { continue }
            let job = BuildJob(input: input)
            jobs.append(job)
            added.append(job.id)
        }
        startNextIfNeeded()
        return added
    }

    nonisolated public static func makeInput(_ url: URL) -> BuildInput? {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
        let isDirectory = values?.isDirectory ?? false
        if isDirectory {
            return BuildInput(url: url, kind: .dump, titleIDHint: titleIDHint(for: url))
        }
        guard url.pathExtension.lowercased() == "nup" else { return nil }
        return BuildInput(url: url, kind: .nup, titleIDHint: titleIDHint(for: url))
    }

    nonisolated public static func titleIDHint(for url: URL) -> String {
        var names = [url.lastPathComponent]
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
            let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        {
            var count = 0
            for case let child as URL in enumerator {
                names.append(child.lastPathComponent)
                count += 1
                if count >= 200 { break }
            }
        }
        for name in names {
            if let titleID = firstTitleID(in: name) {
                return titleID
            }
        }
        let stem = url.deletingPathExtension().lastPathComponent
        let safe = stem.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" ? Character(scalar) : "-"
        }
        let cleaned = String(safe).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? "UNKNOWN" : cleaned
    }

    nonisolated private static func firstTitleID(in text: String) -> String? {
        var run = ""
        for character in text.uppercased() {
            if character.isHexDigit {
                run.append(character)
                if run.count == 16 { return run }
            } else {
                run.removeAll(keepingCapacity: true)
            }
        }
        return nil
    }

    public func cancel(_ jobID: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        if jobs[index].state == .queued {
            jobs[index].state = .cancelled
            jobs[index].finishedAt = Date()
            return
        }
        guard jobs[index].state.isActive else { return }
        jobs[index].cancelRequested = true
        jobs[index].log.append("Cancel requested.")
        activeTask?.cancel()
        activeProcess?.terminate()
    }

    public func cancelAll() {
        for job in jobs where job.state == .queued || job.state.isActive {
            cancel(job.id)
        }
    }

    public func clearFinished() {
        jobs.removeAll { !$0.state.isActive && $0.state != .queued }
    }

    public func preflight(for url: URL) async -> PreflightReport {
        let script = settings.value.nxnativeURL.appendingPathComponent("scripts/build_ipa_from_nsp.py")
        var checks: [PreflightCheck] = []
        let scriptExists = FileManager.default.fileExists(atPath: script.path)
        checks.append(
            PreflightCheck(
                id: "nxnative",
                title: "nxnative checkout",
                status: scriptExists ? .pass : .fail,
                detail: scriptExists ? script.path : "Missing \(script.path). Set the nxnative path in Settings."
            )
        )

        if let problem = Self.inputLayoutProblem(url) {
            checks.append(PreflightCheck(id: "input", title: "Game input", status: .fail, detail: problem))
        } else {
            checks.append(PreflightCheck(id: "input", title: "Game input", status: .pass, detail: url.path))
        }

        if let xcode = try? await ChildProcess.run(executable: URL(fileURLWithPath: "/usr/bin/xcode-select"), arguments: ["-p"]) {
            let path = xcode.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            checks.append(
                PreflightCheck(
                    id: "xcode",
                    title: "Xcode command line tools",
                    status: xcode.exit.succeeded && !path.isEmpty ? .pass : .fail,
                    detail: xcode.exit.succeeded ? path : xcode.stderr
                )
            )
        } else {
            checks.append(PreflightCheck(id: "xcode", title: "Xcode command line tools", status: .fail, detail: "xcode-select could not run."))
        }

        if let metal = try? await ChildProcess.run(executable: URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: ["--find", "metal"]) {
            let path = metal.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            checks.append(
                PreflightCheck(
                    id: "metal",
                    title: "Metal toolchain",
                    status: metal.exit.succeeded ? .pass : .fail,
                    detail: metal.exit.succeeded ? path : "Install the Metal toolchain from Xcode Settings > Components."
                )
            )
        } else {
            checks.append(PreflightCheck(id: "metal", title: "Metal toolchain", status: .fail, detail: "xcrun could not run."))
        }

        let pythonCommand = pythonExecutable
        if let python = try? await ChildProcess.run(executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: [pythonCommand, "--version"]) {
            checks.append(
                PreflightCheck(
                    id: "python",
                    title: "Python 3",
                    status: python.exit.succeeded ? .pass : .fail,
                    detail: python.exit.succeeded ? "\(python.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) (\(pythonCommand))" : python.stderr
                )
            )
        } else {
            checks.append(PreflightCheck(id: "python", title: "Python 3", status: .fail, detail: "\(pythonCommand) could not run."))
        }

        for (tool, install) in [("zstd", "brew install zstd"), ("make", "Install Xcode"), ("glslangValidator", "brew install glslang")] {
            if let found = try? await ChildProcess.run(executable: URL(fileURLWithPath: "/usr/bin/which"), arguments: [tool], environment: ["PATH": buildPATH]) {
                let path = found.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                checks.append(
                    PreflightCheck(
                        id: "tool-\(tool)",
                        title: tool,
                        status: found.exit.succeeded ? .pass : .fail,
                        detail: found.exit.succeeded ? path : install
                    )
                )
            } else {
                checks.append(PreflightCheck(id: "tool-\(tool)", title: tool, status: .fail, detail: install))
            }
        }

        let inputSize = await Task.detached(priority: .utility) { Self.size(of: url) }.value
        let required = inputSize * 2 + 10_000_000_000
        let available = Self.freeSpace(at: AppPaths.work)
        let gigabytes = Double(available) / 1_000_000_000
        let needed = Double(required) / 1_000_000_000
        checks.append(
            PreflightCheck(
                id: "disk",
                title: "Free disk space",
                status: available >= required ? .pass : .fail,
                detail: String(format: "%.1f GB free, %.1f GB needed", gigabytes, needed)
            )
        )

        let report = PreflightReport(checks: checks)
        lastPreflight = report
        return report
    }

    public func updateNXNative() async -> Result<NXNativeUpdate, Error> {
        let repo = settings.value.nxnativeURL
        guard FileManager.default.fileExists(atPath: repo.appendingPathComponent(".git").path) else {
            return .failure(Self.error("The nxnative folder is not a git checkout."))
        }
        do {
            let before = try await Self.git(["rev-parse", "HEAD"], at: repo)
            let pull = try await ChildProcess.run(
                executable: URL(fileURLWithPath: "/usr/bin/git"),
                arguments: ["-C", repo.path, "pull", "--ff-only"],
                environment: ["GIT_TERMINAL_PROMPT": "0"]
            )
            guard pull.exit.succeeded else {
                return .failure(Self.error(pull.stderr.isEmpty ? pull.stdout : pull.stderr))
            }
            let after = try await Self.git(["rev-parse", "HEAD"], at: repo)
            let files = before == after ? [] : try await Self.git(["diff", "--name-only", "\(before)..\(after)"], at: repo)
                .split(separator: "\n").map(String.init)
            let shaderChanged = files.contains {
                $0.contains("dm/gfx") || $0.contains("shader") || $0.contains("dmsh_chain")
            }
            let update = NXNativeUpdate(
                oldCommit: before,
                newCommit: after,
                changedFiles: files,
                shaderChainChanged: shaderChanged
            )
            lastUpdate = update
            if update.changed {
                rebuildSuggestions = suggestedRebuilds()
            }
            return .success(update)
        } catch {
            return .failure(error)
        }
    }

    public func prepareEnvironment(pull: Bool) async -> Result<BuildEnvironmentStatus, Error> {
        if let environmentTask {
            return await environmentTask.value
        }
        let task = Task { @MainActor [weak self] in
            guard let self else {
                return Result<BuildEnvironmentStatus, Error>.failure(Self.error("The build environment is unavailable."))
            }
            return await self.performPrepareEnvironment(pull: pull)
        }
        environmentTask = task
        let result = await task.value
        environmentTask = nil
        return result
    }

    private func performPrepareEnvironment(pull: Bool) async -> Result<BuildEnvironmentStatus, Error> {
        environmentBusy = true
        defer { environmentBusy = false }
        let repo = settings.value.nxnativeURL
        let script = repo.appendingPathComponent("scripts/build_ipa_from_nsp.py")
        guard FileManager.default.fileExists(atPath: script.path) else {
            let message = "nxnative is not set up at \(repo.path)."
            environmentMessage = message
            return .failure(Self.error(message))
        }

        var updated = false
        var warning: String?
        if pull {
            environmentMessage = "Updating nxnative…"
            switch await updateNXNative() {
            case .success(let update):
                updated = update.changed
            case .failure(let error):
                warning = "nxnative update failed: \(error.localizedDescription)"
            }
        }

        environmentMessage = "Checking Python tools…"
        do {
            try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
            if !FileManager.default.isExecutableFile(atPath: Self.venvPython.path) {
                guard let basePython = await findBasePython() else {
                    throw Self.error("Python 3.12 or newer is required. Install it (brew install python) or put it on PATH.")
                }
                resolvedBasePython = basePython
                environmentMessage = "Creating the Python environment…"
                let made = try await ChildProcess.run(
                    executable: URL(fileURLWithPath: "/usr/bin/env"),
                    arguments: [basePython, "-m", "venv", Self.venvURL.path]
                )
                guard made.exit.succeeded else {
                    throw Self.error("Could not create the Python environment: \(Self.lastLines(made.stderr.isEmpty ? made.stdout : made.stderr))")
                }
            }

            var toolsInstalled = false
            let requirements = repo.appendingPathComponent(".github/requirements/tools.txt")
            if FileManager.default.fileExists(atPath: requirements.path) {
                let stamp = Self.requirementsStamp(requirements)
                let marker = Self.venvURL.appendingPathComponent(".nxshell-tools-ready")
                let saved = try? String(contentsOf: marker, encoding: .utf8)
                if saved != stamp {
                    environmentMessage = "Installing nxnative's Python tools…"
                    let installed = try await ChildProcess.run(
                        executable: Self.venvPython,
                        arguments: ["-m", "pip", "install", "--disable-pip-version-check", "-r", requirements.path],
                        environment: ["PIP_DISABLE_PIP_VERSION_CHECK": "1"]
                    )
                    guard installed.exit.succeeded else {
                        throw Self.error("Installing the Python tools failed: \(Self.lastLines(installed.stderr.isEmpty ? installed.stdout : installed.stderr))")
                    }
                    try stamp.write(to: marker, atomically: true, encoding: .utf8)
                    toolsInstalled = true
                }
            } else {
                warning = [warning, "nxnative has no .github/requirements/tools.txt; using system Python."]
                    .compactMap { $0 }.joined(separator: " ")
            }

            let commit = try? await Self.git(["rev-parse", "--short", "HEAD"], at: repo)
            let python = venvIsReady ? Self.venvPython.path : "python3"
            var parts: [String] = []
            if updated { parts.append("nxnative updated") }
            if toolsInstalled { parts.append("Python tools installed") }
            if parts.isEmpty { parts.append("Build environment ready") }
            if let warning { parts.append(warning) }
            let status = BuildEnvironmentStatus(
                commit: commit,
                updated: updated,
                toolsInstalled: toolsInstalled,
                pythonPath: python,
                warning: warning,
                summary: parts.joined(separator: " · ")
            )
            lastEnvironment = status
            environmentMessage = status.summary
            return .success(status)
        } catch {
            environmentMessage = error.localizedDescription
            return .failure(error)
        }
    }

    public func rebuildSuggestedGames() {
        let inputs = rebuildSuggestions
        rebuildSuggestions = []
        enqueue(inputs.map(\.url))
    }

    public func cleanCache() throws -> Int64 {
        guard activeJobID == nil else {
            throw Self.error("A build is running. Cancel it before cleaning the cache.")
        }
        let fileManager = FileManager.default
        let urls = (try? fileManager.contentsOfDirectory(at: AppPaths.work, includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: [])) ?? []
        var freed: Int64 = 0
        for url in urls {
            freed += Int64(Self.size(of: url))
            try fileManager.removeItem(at: url)
        }
        return freed
    }

    public func configureWatcher(enabled: Bool, folder: URL) {
        watchTask?.cancel()
        watchTask = nil
        watcherRunning = enabled
        guard enabled else { return }
        let known = Set(Self.watchedFiles(in: folder))
        watchTask = Task { [weak self] in
            var seen = known
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                let current = Self.watchedFiles(in: folder)
                let fresh = current.filter { !seen.contains($0) }
                seen.formUnion(current)
                if !fresh.isEmpty {
                    self.enqueue(fresh)
                    self.notice = "Found \(fresh.count) new build input\(fresh.count == 1 ? "" : "s")."
                }
            }
        }
    }

    nonisolated private static func watchedFiles(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter {
            $0.pathExtension.lowercased() == "nup" || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        .sorted { $0.path < $1.path }
    }

    private func startNextIfNeeded() {
        guard activeJobID == nil, let job = jobs.first(where: { $0.state == .queued }) else { return }
        activeJobID = job.id
        activeTask = Task { [weak self] in
            await self?.run(job.id)
        }
    }

    private func run(_ jobID: UUID) async {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        let input = jobs[index].input
        update(jobID) {
            $0.state = .checking
            $0.startedAt = Date()
            $0.log.append("Checking the build environment…")
        }

        switch await prepareEnvironment(pull: settings.value.autoPrepareBuilds) {
        case .success(let status):
            update(jobID) { $0.log.append("Build environment: \(status.summary)") }
        case .failure(let error):
            fail(jobID, "Build environment: \(error.localizedDescription)")
            finishActive()
            return
        }

        let report = await preflight(for: input.url)
        lastPreflight = report
        for check in report.checks {
            update(jobID) { $0.log.append("[\(check.status.rawValue.uppercased())] \(check.title): \(check.detail)") }
        }
        guard report.canBuild else {
            update(jobID) {
                $0.state = .failed
                $0.errorMessage = "Pre-flight checks failed."
                $0.finishedAt = Date()
            }
            finishActive()
            return
        }
        guard !Task.isCancelled, jobs.first(where: { $0.id == jobID })?.cancelRequested != true else {
            update(jobID) {
                $0.state = .cancelled
                $0.finishedAt = Date()
            }
            finishActive()
            return
        }

        let script = settings.value.nxnativeURL.appendingPathComponent("scripts/build_ipa_from_nsp.py")
        let work = AppPaths.work.appendingPathComponent(jobs[index].titleID, isDirectory: true)
        let library = settings.value.libraryURL
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        } catch {
            fail(jobID, error.localizedDescription)
            finishActive()
            return
        }

        sleepLock.acquire("build-\(jobID.uuidString)")
        let process: ChildProcess
        do {
            process = try ChildProcess.spawn(
                executable: URL(fileURLWithPath: "/usr/bin/env"),
                arguments: [
                    pythonExecutable, script.path, input.url.path,
                    "--platform", "mac-app",
                    "--work-dir", work.path,
                    "-o", library.path,
                    "--progress", "json",
                ],
                environment: ["PYTHONUNBUFFERED": "1", "PATH": buildPATH]
            )
        } catch {
            sleepLock.release("build-\(jobID.uuidString)")
            fail(jobID, error.localizedDescription)
            finishActive()
            return
        }

        activeProcess = process
        update(jobID) {
            $0.state = .running
            $0.log.append("Building \(input.url.lastPathComponent)…")
        }

        let (stream, continuation) = AsyncStream<BuildEvent>.makeStream(bufferingPolicy: .bufferingNewest(8192))
        process.readStdoutLines { continuation.yield(.stdout($0)) }
        process.readStderrLines { continuation.yield(.stderr($0)) }
        Task.detached {
            let exit = await process.wait()
            continuation.yield(.exit(exit))
            continuation.finish()
        }

        var reader = BuildOutputReader()
        var exit: ProcessExit?
        for await event in stream {
            switch event {
            case .stdout(let line):
                let lines = reader.read(line)
                update(jobID) { job in
                    job.log.append(contentsOf: lines)
                    job.progress = reader.progress
                    job.warnings = reader.warnings
                    job.gameName = reader.game.name ?? job.gameName
                    if let titleID = reader.game.titleID, !titleID.isEmpty { job.titleID = titleID }
                    Self.trimLog(&job.log)
                }
            case .stderr(let line):
                update(jobID) {
                    $0.log.append("stderr: \(line)")
                    Self.trimLog(&$0.log)
                }
            case .exit(let status):
                exit = status
            }
        }

        let finalExit = exit ?? ProcessExit(code: -1, signal: nil)
        reader.finish(exit: finalExit)
        let cancelled = jobs.first(where: { $0.id == jobID })?.cancelRequested == true || Task.isCancelled
        activeProcess = nil
        sleepLock.release("build-\(jobID.uuidString)")

        if cancelled {
            update(jobID) {
                $0.state = .cancelled
                $0.finishedAt = Date()
                $0.log.append("Build cancelled.")
            }
        } else if finalExit.succeeded {
            let output = reader.game.output.map { URL(fileURLWithPath: $0) } ?? newestApp(in: library)
            if let output, FileManager.default.fileExists(atPath: output.path) {
                update(jobID) {
                    $0.state = .importing
                    $0.outputURL = output
                    $0.log.append("Built \(output.lastPathComponent). Importing…")
                }
                onAppBuilt?(output)
                recordHistory(titleID: jobs.first(where: { $0.id == jobID })?.titleID ?? input.titleIDHint, input: input.url, output: output)
                update(jobID) {
                    $0.state = .succeeded
                    $0.finishedAt = Date()
                    $0.progress = reader.progress
                    $0.log.append("Ready: \(output.path)")
                }
            } else {
                fail(jobID, "The build finished but no .app was found in the library folder.")
            }
        } else {
            fail(jobID, reader.lastErrorMessage ?? finalExit.summary)
        }
        finishActive()
    }

    private func finishActive() {
        activeJobID = nil
        activeTask = nil
        startNextIfNeeded()
    }

    private func fail(_ jobID: UUID, _ message: String) {
        update(jobID) {
            $0.state = .failed
            $0.errorMessage = message
            $0.finishedAt = Date()
            $0.log.append("Error: \(message)")
        }
    }

    private func update(_ jobID: UUID, _ change: (inout BuildJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        change(&jobs[index])
    }

    private static func trimLog(_ lines: inout [String]) {
        if lines.count > 3000 {
            lines.removeFirst(lines.count - 3000)
        }
    }

    private func newestApp(in folder: URL) -> URL? {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { $0.pathExtension == "app" }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da < db
            }
    }

    private func recordHistory(titleID: String, input: URL, output: URL) {
        history.removeAll { $0.titleID == titleID }
        history.append(BuildHistoryEntry(titleID: titleID, inputPath: input.path, outputPath: output.path, date: Date()))
        if let data = try? JSONEncoder().encode(history) {
            try? data.write(to: historyURL, options: .atomic)
        }
    }

    private func suggestedRebuilds() -> [BuildInput] {
        var seen = Set<String>()
        return history.reversed().compactMap { entry in
            guard seen.insert(entry.titleID).inserted else { return nil }
            let url = URL(fileURLWithPath: entry.inputPath)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return Self.makeInput(url)
        }
    }

    private var venvIsReady: Bool {
        FileManager.default.isExecutableFile(atPath: Self.venvPython.path)
            && FileManager.default.fileExists(atPath: Self.venvURL.appendingPathComponent(".nxshell-tools-ready").path)
    }

    private var pythonExecutable: String {
        venvIsReady ? Self.venvPython.path : resolvedBasePython
    }

    private var buildPATH: String {
        var parts: [String] = []
        if venvIsReady {
            parts.append(Self.venvURL.appendingPathComponent("bin").path)
        }
        parts.append(contentsOf: ["/opt/homebrew/bin", "/usr/local/bin"])
        parts.append(contentsOf: (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init))
        var seen = Set<String>()
        return parts.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }

    private func findBasePython() async -> String? {
        let home = AppPaths.home.path
        var candidates: [String] = []
        for minor in [14, 13, 12] {
            candidates.append("/opt/homebrew/bin/python3.\(minor)")
            candidates.append("/usr/local/bin/python3.\(minor)")
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
            "\(home)/miniconda3/bin/python3",
            "\(home)/anaconda3/bin/python3",
            "\(home)/.local/bin/python3",
            "python3",
        ])
        for candidate in candidates {
            guard let result = try? await ChildProcess.run(
                executable: URL(fileURLWithPath: "/usr/bin/env"),
                arguments: [candidate, "--version"],
                environment: ["PATH": buildPATH]
            ), result.exit.succeeded else { continue }
            let text = result.stdout + " " + result.stderr
            guard let raw = text.split(separator: " ").first(where: { $0.first?.isNumber == true }) else { continue }
            let numbers = raw.split(separator: ".").compactMap { Int($0) }
            guard numbers.count >= 2 else { continue }
            if numbers[0] > 3 || (numbers[0] == 3 && numbers[1] >= 12) {
                return candidate
            }
        }
        return nil
    }

    nonisolated private static func inputLayoutProblem(_ url: URL) -> String? {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return "The input no longer exists."
        }
        if !isDirectory.boolValue {
            return url.pathExtension.lowercased() == "nup" ? nil : "Choose a .nup file or a dump folder."
        }
        if url.lastPathComponent == "updates" {
            return "Choose the game folder that contains updates/, or the version folder inside it, not updates itself."
        }
        let entries = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let packageExtensions: Set<String> = ["nsp", "xci", "nsz", "xcz", "nup"]
        if entries.contains(where: { packageExtensions.contains($0.pathExtension.lowercased()) }) {
            return nil
        }
        if fileManager.fileExists(atPath: url.appendingPathComponent("base/exefs/main.npdm").path)
            || fileManager.fileExists(atPath: url.appendingPathComponent("updates").path)
            || fileManager.fileExists(atPath: url.appendingPathComponent("extract").path)
            || (fileManager.fileExists(atPath: url.appendingPathComponent("exefs/main.npdm").path)
                && fileManager.fileExists(atPath: url.appendingPathComponent("romfs").path))
        {
            return nil
        }
        return "This folder is not a recognized game input. It needs base/, updates/<version>/, exefs/ and romfs/, NSP files, a .nup file, or a build folder."
    }

    nonisolated private static func requirementsStamp(_ file: URL) -> String {
        let attributes = (try? FileManager.default.attributesOfItem(atPath: file.path)) ?? [:]
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "nxshell-tools-1:\(size):\(date)"
    }

    nonisolated private static func lastLines(_ text: String) -> String {
        let lines = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        return lines.suffix(4).joined(separator: "\n")
    }

    nonisolated private static func git(_ arguments: [String], at repo: URL) async throws -> String {
        let result = try await ChildProcess.run(
            executable: URL(fileURLWithPath: "/usr/bin/git"),
            arguments: ["-C", repo.path] + arguments
        )
        guard result.exit.succeeded else {
            throw error(result.stderr.isEmpty ? result.stdout : result.stderr)
        }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func size(of url: URL) -> Int64 {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(values?.fileSize ?? 0)
        }
        var total: Int64 = 0
        if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let child as URL in enumerator {
                let values = try? child.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if values?.isRegularFile == true {
                    total += Int64(values?.fileSize ?? 0)
                }
            }
        }
        return total
    }

    nonisolated private static func freeSpace(at url: URL) -> Int64 {
        let folder = FileManager.default.fileExists(atPath: url.path) ? url : url.deletingLastPathComponent()
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage {
            return important
        }
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    nonisolated private static func error(_ message: String) -> NSError {
        NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
