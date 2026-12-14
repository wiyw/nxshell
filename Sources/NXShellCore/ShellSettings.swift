import Combine
import Foundation

public enum ShellTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case midnight
    case slate
    case crimson
    case ocean
    case forest
    case ember
    case amethyst
    case rose

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .midnight: "Midnight"
        case .slate: "Slate"
        case .crimson: "Crimson"
        case .ocean: "Ocean"
        case .forest: "Forest"
        case .ember: "Ember"
        case .amethyst: "Amethyst"
        case .rose: "Rose"
        }
    }
}

public struct ShellSettings: Codable, Equatable, Sendable {
    public var libraryDirectory: String
    public var nxnativePath: String
    public var autoPrepareBuilds: Bool
    public var nupWatchDirectory: String
    public var watchNupFolder: Bool
    public var fullscreen: Bool
    public var soundsEnabled: Bool
    public var hapticsEnabled: Bool
    public var keepAwake: Bool
    public var theme: ShellTheme
    public var onlineMetadata: Bool
    public var swapFaceButtons: Bool
    public var launchAtLogin: Bool
    public var externalDisplayFullscreen: Bool
    public var lockRefreshRate: Bool
    public var captureEnabled: Bool
    public var cloudSaveFolder: String
    public var perGameButtonSwap: [String: Bool]

    public init(
        libraryDirectory: String = "~/Applications/nxnative",
        nxnativePath: String = "~/nxnative",
        autoPrepareBuilds: Bool = true,
        nupWatchDirectory: String = "~/Games/NUPs",
        watchNupFolder: Bool = false,
        fullscreen: Bool = true,
        soundsEnabled: Bool = true,
        hapticsEnabled: Bool = true,
        keepAwake: Bool = true,
        theme: ShellTheme = .midnight,
        onlineMetadata: Bool = true,
        swapFaceButtons: Bool = false,
        launchAtLogin: Bool = false,
        externalDisplayFullscreen: Bool = true,
        lockRefreshRate: Bool = false,
        captureEnabled: Bool = true,
        cloudSaveFolder: String = "",
        perGameButtonSwap: [String: Bool] = [:]
    ) {
        self.libraryDirectory = libraryDirectory
        self.nxnativePath = nxnativePath
        self.autoPrepareBuilds = autoPrepareBuilds
        self.nupWatchDirectory = nupWatchDirectory
        self.watchNupFolder = watchNupFolder
        self.fullscreen = fullscreen
        self.soundsEnabled = soundsEnabled
        self.hapticsEnabled = hapticsEnabled
        self.keepAwake = keepAwake
        self.theme = theme
        self.onlineMetadata = onlineMetadata
        self.swapFaceButtons = swapFaceButtons
        self.launchAtLogin = launchAtLogin
        self.externalDisplayFullscreen = externalDisplayFullscreen
        self.lockRefreshRate = lockRefreshRate
        self.captureEnabled = captureEnabled
        self.cloudSaveFolder = cloudSaveFolder
        self.perGameButtonSwap = perGameButtonSwap
    }

    private enum CodingKeys: String, CodingKey {
        case libraryDirectory
        case nxnativePath
        case autoPrepareBuilds
        case nupWatchDirectory
        case watchNupFolder
        case fullscreen
        case soundsEnabled
        case hapticsEnabled
        case keepAwake
        case theme
        case onlineMetadata
        case swapFaceButtons
        case launchAtLogin
        case externalDisplayFullscreen
        case lockRefreshRate
        case captureEnabled
        case cloudSaveFolder
        case perGameButtonSwap
    }

    public init(from decoder: Decoder) throws {
        let defaults = ShellSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        libraryDirectory = try container.decodeIfPresent(String.self, forKey: .libraryDirectory) ?? defaults.libraryDirectory
        nxnativePath = try container.decodeIfPresent(String.self, forKey: .nxnativePath) ?? defaults.nxnativePath
        autoPrepareBuilds = try container.decodeIfPresent(Bool.self, forKey: .autoPrepareBuilds) ?? defaults.autoPrepareBuilds
        nupWatchDirectory = try container.decodeIfPresent(String.self, forKey: .nupWatchDirectory) ?? defaults.nupWatchDirectory
        watchNupFolder = try container.decodeIfPresent(Bool.self, forKey: .watchNupFolder) ?? defaults.watchNupFolder
        fullscreen = try container.decodeIfPresent(Bool.self, forKey: .fullscreen) ?? defaults.fullscreen
        soundsEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundsEnabled) ?? defaults.soundsEnabled
        hapticsEnabled = try container.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? defaults.hapticsEnabled
        keepAwake = try container.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? defaults.keepAwake
        theme = try container.decodeIfPresent(ShellTheme.self, forKey: .theme) ?? defaults.theme
        onlineMetadata = try container.decodeIfPresent(Bool.self, forKey: .onlineMetadata) ?? defaults.onlineMetadata
        swapFaceButtons = try container.decodeIfPresent(Bool.self, forKey: .swapFaceButtons) ?? defaults.swapFaceButtons
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        externalDisplayFullscreen = try container.decodeIfPresent(Bool.self, forKey: .externalDisplayFullscreen) ?? defaults.externalDisplayFullscreen
        lockRefreshRate = try container.decodeIfPresent(Bool.self, forKey: .lockRefreshRate) ?? defaults.lockRefreshRate
        captureEnabled = try container.decodeIfPresent(Bool.self, forKey: .captureEnabled) ?? defaults.captureEnabled
        cloudSaveFolder = try container.decodeIfPresent(String.self, forKey: .cloudSaveFolder) ?? defaults.cloudSaveFolder
        perGameButtonSwap = try container.decodeIfPresent([String: Bool].self, forKey: .perGameButtonSwap) ?? defaults.perGameButtonSwap
    }

    public var libraryURL: URL { AppPaths.expanded(libraryDirectory) }
    public var nxnativeURL: URL { AppPaths.expanded(nxnativePath) }
    public var nupWatchURL: URL { AppPaths.expanded(nupWatchDirectory) }

    public func buttonSwap(for titleID: String) -> Bool {
        perGameButtonSwap[titleID] ?? swapFaceButtons
    }
}

@MainActor
public final class SettingsStore: ObservableObject {
    @Published public private(set) var value: ShellSettings
    @Published public private(set) var lastError: String?

    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL = AppPaths.settingsFile) {
        self.fileURL = fileURL
        encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        decoder = JSONDecoder()
        do {
            let data = try Data(contentsOf: fileURL)
            value = try decoder.decode(ShellSettings.self, from: data)
        } catch {
            value = ShellSettings()
        }
    }

    public func update(_ change: (inout ShellSettings) -> Void) {
        var next = value
        change(&next)
        guard next != value else { return }
        value = next
        save()
    }

    public func set(_ keyPath: WritableKeyPath<ShellSettings, Bool>, _ newValue: Bool) {
        update { $0[keyPath: keyPath] = newValue }
    }

    public func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(value)
            try data.write(to: fileURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Could not save settings: \(error.localizedDescription)"
        }
    }

    public func reload() {
        do {
            let data = try Data(contentsOf: fileURL)
            value = try decoder.decode(ShellSettings.self, from: data)
            lastError = nil
        } catch {
            lastError = "Could not load settings: \(error.localizedDescription)"
        }
    }
}
