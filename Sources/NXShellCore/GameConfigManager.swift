import Combine
import Foundation

public enum SettingSource: String, Equatable, Sendable {
    case session
    case envFile
    case bundleEnv
    case savedChoice
    case testedDefault

    public var label: String {
        switch self {
        case .session: "This launch"
        case .envFile: "env.txt"
        case .bundleEnv: "Game default file"
        case .savedChoice: "Saved choice"
        case .testedDefault: "Tested default"
        }
    }
}

public struct GameSettingRow: Identifiable, Equatable, Sendable {
    public let setting: LauncherSetting
    public let value: String
    public let source: SettingSource

    public var id: String { setting.env }
    public var isFixed: Bool { source == .envFile || source == .bundleEnv || source == .session }
}

public struct GameConfiguration: Equatable, Sendable {
    public let launcher: LauncherSettings?
    public let env: EnvFile
    public let savedChoices: [String: String]
    public let sessionOverrides: [String: String]
    public let rows: [GameSettingRow]

    public var sections: [String] {
        var seen = Set<String>()
        return rows.compactMap { seen.insert($0.setting.section).inserted ? $0.setting.section : nil }
    }

    public func rows(in section: String) -> [GameSettingRow] {
        rows.filter { row in
            guard row.setting.section == section else { return false }
            guard let needs = row.setting.needs else { return true }
            return rows.first { $0.setting.env == needs.env }?.value == needs.value
        }
    }
}

public struct GameLaunchOptions: Sendable {
    public var profileID: String?
    public var userSlot: Int
    public var sessionOverrides: [String: String]
    public var backupSave: Bool

    public init(profileID: String? = nil, userSlot: Int = 1, sessionOverrides: [String: String] = [:], backupSave: Bool = true) {
        self.profileID = profileID
        self.userSlot = userSlot
        self.sessionOverrides = sessionOverrides
        self.backupSave = backupSave
    }
}

public struct RunningGameSession: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let titleID: String
    public let gameName: String
    public let bundleID: String
    public let appURL: URL
    public let startedAt: Date
    public let logURL: URL
    public let eventsURL: URL
    public let profileID: String
    public let pid: Int32
}

public enum PrewarmOutcome: String, Sendable {
    case updated
    case up_to_date
    case not_found
    case failed
    case unavailable
    case unsupported
    case badReply

    public var title: String {
        switch self {
        case .updated: "Prewarm list updated"
        case .up_to_date: "Prewarm list is current"
        case .not_found: "No prewarm list online"
        case .failed: "Prewarm update failed"
        case .unavailable: "Prewarm update unavailable"
        case .unsupported: "This game has no prewarm command"
        case .badReply: "Unexpected reply from the game"
        }
    }
}

public struct PrewarmResult: Equatable, Sendable {
    public let outcome: PrewarmOutcome
    public let pipelines: Int
    public let message: String
}

@MainActor
public final class GameConfigManager: ObservableObject {
    @Published public private(set) var configurations: [String: GameConfiguration] = [:]
    @Published public private(set) var runningSession: RunningGameSession?
    @Published public private(set) var lastPrewarm: PrewarmResult?
    @Published public var notice: String?
    @Published public var lastError: String?

    public var onGameFinished: (@MainActor (Game, ProcessExit, RunningGameSession) -> Void)?

    private let settings: SettingsStore
    private let sleepLock: SleepLock
    private let playtime: PlaytimeStore
    private var activeProcess: ChildProcess?
    private var activeGame: Game?
    private var sessionTask: Task<Void, Never>?
    private var logWriter: LineLogWriter?

    public init(settings: SettingsStore, sleepLock: SleepLock, playtime: PlaytimeStore) {
        self.settings = settings
        self.sleepLock = sleepLock
        self.playtime = playtime
    }

    public var isGameRunning: Bool { runningSession != nil }

    public func refresh(_ games: [Game]) {
        configurations = Dictionary(uniqueKeysWithValues: games.map { ($0.id, loadConfiguration($0)) })
    }

    public func configuration(for game: Game) -> GameConfiguration {
        if let existing = configurations[game.id] { return existing }
        let loaded = loadConfiguration(game)
        configurations[game.id] = loaded
        return loaded
    }

    public func cachedConfiguration(for game: Game) -> GameConfiguration? {
        configurations[game.id]
    }

    public func setSetting(_ game: Game, env: String, value: String) {
        guard let launcher = configuration(for: game).launcher, let setting = launcher[env] else { return }
        if setting.same(value, setting.defaultValue) {
            SavedChoices.remove("launcher.\(env)", domain: game.bundleID)
        } else {
            SavedChoices.setString(value, key: "launcher.\(env)", domain: game.bundleID)
        }
        configurations[game.id] = loadConfiguration(game)
    }

    public func resetSettings(_ game: Game) {
        guard let launcher = configuration(for: game).launcher else { return }
        for setting in launcher.settings {
            SavedChoices.remove("launcher.\(setting.env)", domain: game.bundleID)
        }
        configurations[game.id] = loadConfiguration(game)
    }

    public func setEnvFileValue(_ game: Game, key: String, value: String?) {
        var env = (try? EnvFile(url: envURL(game))) ?? EnvFile()
        env.set(key, value)
        do {
            try env.write(to: envURL(game))
            configurations[game.id] = loadConfiguration(game)
            lastError = nil
        } catch {
            lastError = "Could not write env.txt: \(error.localizedDescription)"
        }
    }

    public func envURL(_ game: Game) -> URL {
        game.supportURL.appendingPathComponent("env.txt")
    }

    public func launch(_ game: Game, options: GameLaunchOptions = GameLaunchOptions()) async throws -> UUID {
        guard runningSession == nil else {
            throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "A game is already running."])
        }
        guard FileManager.default.isExecutableFile(atPath: game.executableURL.path) else {
            throw NSError(domain: "nxshell", code: 2, userInfo: [NSLocalizedDescriptionKey: "The game's nxnative executable is missing."])
        }

        let profileStore = SaveProfileStore(titleID: game.titleID)
        let cheats = CheatStore(titleID: game.titleID)
        let mods = ModStore(titleID: game.titleID)
        let profile: PlayerProfile
        if let profileID = options.profileID, let match = profileStore.profiles.first(where: { $0.id == profileID }) {
            profile = match
            profileStore.activate(match.id)
        } else {
            profile = profileStore.activeProfile
        }
        let saveURL = profileStore.saveURL(for: profile)
        try FileManager.default.createDirectory(at: saveURL, withIntermediateDirectories: true)

        let hasCheats = cheats.enabledTotal > 0 && !cheats.masterDisabled
        let hasMods = mods.enabledCount > 0
        if options.backupSave && (hasCheats || hasMods) {
            _ = try? await profileStore.snapshotSave(reason: hasCheats && hasMods ? "Cheats and mods" : hasCheats ? "Cheats" : "Mods")
        }

        let configuration = loadConfiguration(game)
        var environment = options.sessionOverrides
        for key in ["DM_LAUNCHER"] { environment.removeValue(forKey: key) }
        environment["DM_LAUNCHER"] = "0"
        if !profile.isDefault {
            environment["DM_SAVE"] = saveURL.path
        }
        if (2...8).contains(options.userSlot) {
            environment["DM_USER"] = String(options.userSlot)
        }
        for row in configuration.rows where row.source == .session {
            environment[row.setting.env] = row.value
        }
        if settings.value.buttonSwap(for: game.titleID), environment["DM_PAD_MAP"] == nil,
            configuration.env.value(for: "DM_PAD_MAP") == nil,
            SavedChoices.string("launcher.DM_PAD_MAP", domain: game.bundleID) == nil
        {
            environment["DM_PAD_MAP"] = "A=B,B=A,X=Y,Y=X"
        }

        let stamp = Self.stamp(Date())
        try FileManager.default.createDirectory(at: AppPaths.sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: AppPaths.logs, withIntermediateDirectories: true)
        let eventsURL = AppPaths.sessions.appendingPathComponent("\(game.titleID)-\(stamp).jsonl")
        let logURL = AppPaths.logs.appendingPathComponent("\(game.titleID)-\(stamp).log")
        environment["DM_EVENTS"] = eventsURL.path

        let writer = LineLogWriter(url: logURL)
        let process: ChildProcess
        do {
            process = try ChildProcess.spawn(
                executable: game.executableURL,
                arguments: [],
                environment: environment,
                currentDirectory: game.appURL
            )
        } catch {
            throw error
        }
        logWriter = writer
        activeProcess = process
        activeGame = game
        let session = RunningGameSession(
            id: UUID(),
            titleID: game.titleID,
            gameName: game.name,
            bundleID: game.bundleID,
            appURL: game.appURL,
            startedAt: Date(),
            logURL: logURL,
            eventsURL: eventsURL,
            profileID: profile.id,
            pid: process.pid
        )
        runningSession = session
        playtime.start(titleID: game.titleID)
        if settings.value.keepAwake {
            sleepLock.acquire("game-\(game.titleID)")
        }
        writer.write("Started \(game.name) (\(game.bundleID)) pid \(process.pid) profile \(profile.name)")
        for (key, value) in environment.sorted(by: { $0.key < $1.key }) {
            writer.write("env \(key)=\(value)")
        }
        process.readStdoutLines { writer.write($0) }
        process.readStderrLines { writer.write("stderr: \($0)") }

        sessionTask = Task { [weak self] in
            let exit = await process.wait()
            try? await Task.sleep(for: .milliseconds(80))
            await self?.finish(session: session, exit: exit)
        }
        return session.id
    }

    public func terminateRunningGame() {
        guard let process = activeProcess else { return }
        logWriter?.write("Terminating the game at the player's request.")
        process.terminate()
    }

    public func prewarm(_ game: Game) async -> PrewarmResult {
        let commands = infoValue(game, key: "DMLauncherCommands") as? [String] ?? []
        guard commands.contains("update-prewarm") else {
            let result = PrewarmResult(outcome: .unsupported, pipelines: 0, message: "This app does not advertise the update-prewarm command.")
            lastPrewarm = result
            return result
        }
        guard FileManager.default.isExecutableFile(atPath: game.executableURL.path) else {
            let result = PrewarmResult(outcome: .failed, pipelines: 0, message: "The nxnative executable is missing.")
            lastPrewarm = result
            return result
        }
        do {
            let run = try await ChildProcess.run(
                executable: game.executableURL,
                arguments: ["--update-prewarm"],
                currentDirectory: game.appURL
            )
            let jsonLine = run.stdout.components(separatedBy: .newlines).last { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }
            let result: PrewarmResult
            if let jsonLine, let data = jsonLine.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let raw = object["result"] as? String
            {
                result = PrewarmResult(
                    outcome: PrewarmOutcome(rawValue: raw) ?? .badReply,
                    pipelines: object["pipelines"] as? Int ?? 0,
                    message: object["message"] as? String ?? ""
                )
            } else {
                result = PrewarmResult(
                    outcome: run.exit.succeeded ? .badReply : .failed,
                    pipelines: 0,
                    message: run.stderr.isEmpty ? run.stdout : run.stderr
                )
            }
            lastPrewarm = result
            return result
        } catch {
            let result = PrewarmResult(outcome: .failed, pipelines: 0, message: error.localizedDescription)
            lastPrewarm = result
            return result
        }
    }

    public func exportPrewarm(_ game: Game, to destination: URL) throws {
        let file = try findPrewarmFile(in: game.supportURL)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: file, to: destination)
    }

    public func importPrewarm(_ game: Game, from source: URL) throws {
        try FileManager.default.createDirectory(at: game.supportURL, withIntermediateDirectories: true)
        let destination = game.supportURL.appendingPathComponent("pso_user.tsv")
        let data = try Data(contentsOf: source)
        try data.write(to: destination, options: .atomic)
    }

    private func findPrewarmFile(in folder: URL) throws -> URL {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "No prewarm list is stored for this game."])
        }
        for case let url as URL in enumerator where url.lastPathComponent == "pso_user.tsv" {
            return url
        }
        throw NSError(domain: "nxshell", code: 1, userInfo: [NSLocalizedDescriptionKey: "No pso_user.tsv is stored for this game."])
    }

    private func finish(session: RunningGameSession, exit: ProcessExit) async {
        logWriter?.write("Game exited: \(exit.summary)")
        logWriter?.close()
        logWriter = nil
        activeProcess = nil
        playtime.finish(titleID: session.titleID)
        sleepLock.release("game-\(session.titleID)")
        runningSession = nil
        sessionTask = nil
        let game = activeGame
        activeGame = nil
        if let game {
            onGameFinished?(game, exit, session)
        }
    }

    private func loadConfiguration(_ game: Game) -> GameConfiguration {
        let launcher = LauncherSettings.read(game.launcherSettingsURL)
        let env = (try? EnvFile(url: envURL(game))) ?? EnvFile()
        let bundleEnv = (try? EnvFile(url: game.envURL)) ?? EnvFile()
        var saved: [String: String] = [:]
        if let launcher {
            for setting in launcher.settings {
                if let value = SavedChoices.string("launcher.\(setting.env)", domain: game.bundleID) {
                    saved[setting.env] = value
                }
            }
        }
        let sessionOverrides: [String: String] = [:]
        let rows: [GameSettingRow] = launcher?.settings.compactMap { setting in
            let value: String
            let source: SettingSource
            if let override = sessionOverrides[setting.env] {
                value = override
                source = .session
            } else if let file = env.value(for: setting.env) {
                value = file
                source = .envFile
            } else if let file = bundleEnv.value(for: setting.env) {
                value = file
                source = .bundleEnv
            } else if let savedValue = saved[setting.env], setting.accepts(savedValue) {
                value = savedValue
                source = .savedChoice
            } else {
                value = setting.defaultValue
                source = .testedDefault
            }
            return GameSettingRow(setting: setting, value: value, source: source)
        } ?? []
        return GameConfiguration(
            launcher: launcher,
            env: env,
            savedChoices: saved,
            sessionOverrides: sessionOverrides,
            rows: rows
        )
    }

    private func infoValue(_ game: Game, key: String) -> Any? {
        guard let data = try? Data(contentsOf: game.infoPlistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return plist[key]
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}

private final class LineLogWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var handle: FileHandle?
    private let formatter: DateFormatter

    init(url: URL) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
    }

    func write(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return }
        let text = "[\(formatter.string(from: Date()))] \(line)\n"
        if let data = text.data(using: .utf8) {
            try? handle.write(contentsOf: data)
        }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        try? handle?.close()
        handle = nil
    }
}
