import Foundation

@MainActor
public final class SleepLock {
    public private(set) var activeTokens: Set<String> = []

    private var process: ChildProcess?

    public init() {}

    public var isActive: Bool { !activeTokens.isEmpty }

    public func acquire(_ token: String) {
        activeTokens.insert(token)
        startIfNeeded()
    }

    public func release(_ token: String) {
        activeTokens.remove(token)
        if activeTokens.isEmpty {
            process?.terminate()
            process = nil
        }
    }

    public func releaseAll() {
        activeTokens.removeAll()
        process?.terminate()
        process = nil
    }

    private func startIfNeeded() {
        guard process == nil else { return }
        do {
            process = try ChildProcess.spawn(
                executable: URL(fileURLWithPath: "/usr/bin/caffeinate"),
                arguments: ["-dims"]
            )
        } catch {
            process = nil
        }
    }
}
