import AppKit
import Combine
import Foundation
import NXShellCore

enum AppSection: String, CaseIterable, Identifiable {
    case library
    case builds
    case media
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: "Library"
        case .builds: "Builds"
        case .media: "Media"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .library: "square.grid.2x2.fill"
        case .builds: "hammer.fill"
        case .media: "photo.on.rectangle.angled"
        case .settings: "gearshape.fill"
        }
    }

    var screenID: String { "section-\(rawValue)" }
}

enum LibrarySort: String, CaseIterable {
    case name
    case recent
    case titleID

    var title: String {
        switch self {
        case .name: "A–Z"
        case .recent: "Recent"
        case .titleID: "Title ID"
        }
    }

    var next: LibrarySort {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return .name }
        return all[(index + 1) % all.count]
    }
}

struct ToastMessage: Identifiable, Equatable {
    enum Style {
        case info
        case success
        case error
    }

    let id = UUID()
    let text: String
    let style: Style
}

@MainActor
final class AppModel: ObservableObject {
    let settings: SettingsStore
    let sleepLock: SleepLock
    let playtime: PlaytimeStore
    let metadata: MetadataService
    let library: LibraryStore
    let gameConfig: GameConfigManager
    let builds: BuildManager
    let controller: ControllerHub
    let audio: AudioManager
    let display: DisplayManager
    let media: MediaLibrary
    let capture: CaptureManager
    let system: SystemManager
    let diagnostics: DiagnosticsService

    @Published var section: AppSection = .library
    @Published var libraryIndex = 0
    @Published var librarySort: LibrarySort = .name
    @Published var toast: ToastMessage?
    @Published private(set) var activeSession: RunningGameSession?

    private let keyboard = KeyboardMonitor()
    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?
    private var started = false
    private var lastLockRefreshRate: Bool?

    init() {
        let settings = SettingsStore()
        let sleepLock = SleepLock()
        let playtime = PlaytimeStore()
        let metadata = MetadataService(settings: settings)
        let library = LibraryStore(settings: settings, playtime: playtime, metadata: metadata)
        let gameConfig = GameConfigManager(settings: settings, sleepLock: sleepLock, playtime: playtime)
        let builds = BuildManager(settings: settings, sleepLock: sleepLock)
        let controller = ControllerHub()
        let audio = AudioManager()
        let display = DisplayManager()
        let media = MediaLibrary()
        let capture = CaptureManager(media: media)
        let system = SystemManager()
        let diagnostics = DiagnosticsService()

        self.settings = settings
        self.sleepLock = sleepLock
        self.playtime = playtime
        self.metadata = metadata
        self.library = library
        self.gameConfig = gameConfig
        self.builds = builds
        self.controller = controller
        self.audio = audio
        self.display = display
        self.media = media
        self.capture = capture
        self.system = system
        self.diagnostics = diagnostics

        wire()
    }

    var theme: ConsoleTheme { settings.value.theme.console }

    var sortedGames: [Game] {
        let games = library.games
        switch librarySort {
        case .name:
            return games.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .recent:
            return games.sorted {
                let a = playtime.record(for: $0.id)?.lastPlayed ?? .distantPast
                let b = playtime.record(for: $1.id)?.lastPlayed ?? .distantPast
                if a != b { return a > b }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        case .titleID:
            return games.sorted { $0.titleID < $1.titleID }
        }
    }

    var selectedGame: Game? {
        let games = sortedGames
        guard !games.isEmpty else { return nil }
        return games[min(max(libraryIndex, 0), games.count - 1)]
    }

    var isGameRunning: Bool { activeSession != nil }

    func start() async {
        guard !started else { return }
        started = true
        do {
            try AppPaths.prepare()
        } catch {
            showToast("Could not prepare the app folder: \(error.localizedDescription)", style: .error)
        }
        controller.start()
        keyboard.start(controller: controller)
        await library.scan()
        audio.refresh()
        display.refresh()
        if settings.value.lockRefreshRate {
            applyDisplayPreferences()
        }
        system.refreshLoginStatus()
        Task {
            await metadata.sync(games: library.games)
        }
        if settings.value.autoPrepareBuilds {
            Task { [weak self] in
                await self?.bootstrapBuildEnvironment()
            }
        }
    }

    private func bootstrapBuildEnvironment() async {
        if !FileManager.default.fileExists(atPath: settings.value.nxnativeURL.appendingPathComponent("scripts/build_ipa_from_nsp.py").path),
            let found = Self.nxnativeCandidate()
        {
            settings.update { $0.nxnativePath = AppPaths.displayPath(found) }
            showToast("nxnative: \(AppPaths.displayPath(found))")
        }
        switch await builds.prepareEnvironment(pull: true) {
        case .success(let status):
            if status.updated {
                showToast("nxnative updated\(status.commit.map { " to \($0)" } ?? "")", style: .success)
            } else if status.toolsInstalled {
                showToast("nxnative build tools installed", style: .success)
            } else if let warning = status.warning {
                showToast(warning, style: .error)
            }
        case .failure(let error):
            showToast("Build environment: \(error.localizedDescription)", style: .error)
        }
    }

    private static func nxnativeCandidate() -> URL? {
        let home = AppPaths.home
        let candidates = [
            home.appendingPathComponent("nxnative", isDirectory: true),
            home.appendingPathComponent("Projects/nxnative", isDirectory: true),
            home.appendingPathComponent("Developer/nxnative", isDirectory: true),
            home.appendingPathComponent("src/nxnative", isDirectory: true),
            home.appendingPathComponent("code/nxnative", isDirectory: true),
            home.appendingPathComponent("Games/nxnative", isDirectory: true),
            home.appendingPathComponent("Documents/nxnative", isDirectory: true),
            URL(fileURLWithPath: "/Applications/nxnative", isDirectory: true),
        ]
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("scripts/build_ipa_from_nsp.py").path)
        }
    }

    func cycleSection(_ delta: Int) {
        let all = AppSection.allCases
        guard let index = all.firstIndex(of: section) else { return }
        let next = (index + delta + all.count) % all.count
        section = all[next]
    }

    func moveLibrary(rows: Int, columns: Int) {
        let count = sortedGames.count
        guard count > 0 else {
            libraryIndex = 0
            return
        }
        libraryIndex = min(max(libraryIndex + rows * columns, 0), count - 1)
    }

    func selectGame(_ game: Game) {
        if let index = sortedGames.firstIndex(where: { $0.id == game.id }) {
            libraryIndex = index
        }
    }

    func launchSelected() {
        guard let game = selectedGame else { return }
        launch(game)
    }

    func launch(_ game: Game) {
        guard !isGameRunning else {
            showToast("A game is already running.", style: .error)
            return
        }
        Task {
            do {
                _ = try await gameConfig.launch(game)
                if settings.value.captureEnabled {
                    await capture.startRolling(titleID: game.titleID)
                }
                showToast("Playing \(game.name)", style: .success)
            } catch {
                showToast("Could not start \(game.name): \(error.localizedDescription)", style: .error)
            }
        }
    }

    func terminateGame() {
        guard isGameRunning else { return }
        gameConfig.terminateRunningGame()
        showToast("Closing the game…")
    }

    func showToast(_ text: String, style: ToastMessage.Style = .info) {
        toastTask?.cancel()
        let message = ToastMessage(text: text, style: style)
        toast = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.4))
            guard !Task.isCancelled else { return }
            if self?.toast?.id == message.id {
                self?.toast = nil
            }
        }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func applyDisplayPreferences() {
        guard settings.value.lockRefreshRate, let external = display.externalDisplay else { return }
        guard let mode = display.bestMode(on: external.id, lockRefreshRate: true), mode.id != external.currentMode?.id else { return }
        display.setMode(mode, on: external.id)
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    private func wire() {
        settings.$value
            .sink { [weak self] value in
                guard let self else { return }
                self.controller.faceButtonSwap = value.swapFaceButtons
                self.controller.hapticsEnabled = value.hapticsEnabled
                self.builds.configureWatcher(enabled: value.watchNupFolder, folder: value.nupWatchURL)
                if self.lastLockRefreshRate != value.lockRefreshRate {
                    self.lastLockRefreshRate = value.lockRefreshRate
                    if value.lockRefreshRate {
                        self.applyDisplayPreferences()
                    }
                }
            }
            .store(in: &cancellables)

        library.$games
            .sink { [weak self] games in
                guard let self else { return }
                self.libraryIndex = games.isEmpty ? 0 : min(self.libraryIndex, games.count - 1)
                self.gameConfig.refresh(games)
            }
            .store(in: &cancellables)

        controller.inputs
            .sink { [weak self] input in
                self?.handleGlobal(input)
            }
            .store(in: &cancellables)

        gameConfig.$runningSession
            .sink { [weak self] session in
                self?.activeSession = session
            }
            .store(in: &cancellables)

        builds.onAppBuilt = { [weak self] url in
            guard let self else { return }
            Task { @MainActor in
                do {
                    try self.library.importApp(url)
                    await self.library.scan()
                    if let game = self.library.games.first(where: { $0.appURL.standardizedFileURL == url.standardizedFileURL }) {
                        await self.metadata.sync(games: [game], force: true)
                    } else {
                        await self.metadata.sync(games: self.library.games)
                    }
                    self.showToast("Added \(url.deletingPathExtension().lastPathComponent) to the library.", style: .success)
                } catch {
                    self.showToast("Could not import the built game: \(error.localizedDescription)", style: .error)
                }
            }
        }

        gameConfig.onGameFinished = { [weak self] game, exit, session in
            guard let self else { return }
            Task { @MainActor in
                await self.gameFinished(game: game, exit: exit, session: session)
            }
        }
    }

    private func handleGlobal(_ input: ConsoleInput) {
        switch input {
        case .exitChord, .homeHeld:
            if isGameRunning {
                terminateGame()
            } else if input == .homeHeld {
                NSApp.activate(ignoringOtherApps: true)
            }
        case .captureScreenshot:
            guard settings.value.captureEnabled else {
                showToast("Captures are off in Settings.", style: .error)
                return
            }
            Task {
                let item = await capture.screenshot(titleID: gameConfig.runningSession?.titleID)
                if let item {
                    showToast("Saved \(item.name).", style: .success)
                } else if let error = capture.lastError {
                    showToast(error, style: .error)
                }
            }
        case .captureClip:
            guard settings.value.captureEnabled else {
                showToast("Captures are off in Settings.", style: .error)
                return
            }
            Task {
                let item = await capture.saveClip()
                if let item {
                    showToast("Saved \(item.name).", style: .success)
                } else if let error = capture.lastError {
                    showToast(error, style: .error)
                }
            }
        default:
            break
        }
    }

    private func gameFinished(game: Game, exit: ProcessExit, session: RunningGameSession) async {
        await capture.stopRolling()
        await diagnostics.handle(game: game, exit: exit, session: session)
        await library.scan()
        gameConfig.refresh(library.games)
        NSApp.activate(ignoringOtherApps: true)
    }
}
