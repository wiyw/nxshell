import Foundation

public enum AppPaths {
    public static let supportFolderName = "nxshell"

    public static var home: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    public static var support: URL {
        home.appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(supportFolderName, isDirectory: true)
    }

    public static var nxnativeSupport: URL {
        home.appendingPathComponent("Library/Application Support/nxnative", isDirectory: true)
    }

    public static var logs: URL {
        home.appendingPathComponent("Library/Logs/nxshell", isDirectory: true)
    }

    public static var settingsFile: URL { support.appendingPathComponent("settings.json") }
    public static var work: URL { support.appendingPathComponent("work", isDirectory: true) }
    public static var metadata: URL { support.appendingPathComponent("metadata", isDirectory: true) }
    public static var media: URL { support.appendingPathComponent("media", isDirectory: true) }
    public static var snapshots: URL { support.appendingPathComponent("snapshots", isDirectory: true) }
    public static var diagnostics: URL { support.appendingPathComponent("diagnostics", isDirectory: true) }
    public static var sessions: URL { support.appendingPathComponent("sessions", isDirectory: true) }
    public static var profiles: URL { support.appendingPathComponent("profiles", isDirectory: true) }
    public static var playtimeFile: URL { support.appendingPathComponent("playtime.json") }

    public static func gameSupport(_ titleID: String) -> URL {
        nxnativeSupport.appendingPathComponent(titleID, isDirectory: true)
    }

    public static func prepare() throws {
        let fileManager = FileManager.default
        for folder in [support, work, metadata, media, snapshots, diagnostics, sessions, profiles, logs] {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    public static func expanded(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    public static func displayPath(_ url: URL) -> String {
        url.path.replacingOccurrences(of: home.path, with: "~")
    }
}
