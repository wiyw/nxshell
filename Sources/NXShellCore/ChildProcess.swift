import Darwin
import Foundation

public struct ProcessExit: Equatable, Sendable {
    public let code: Int32
    public let signal: Int32?

    public var succeeded: Bool { code == 0 && signal == nil }

    public var summary: String {
        if let signal { return "Stopped by signal \(signal)" }
        return "Exited with code \(code)"
    }
}

public struct CommandResult: Equatable, Sendable {
    public let exit: ProcessExit
    public let stdout: String
    public let stderr: String

    public var combinedOutput: String {
        [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

public enum ChildProcessError: LocalizedError {
    case spawn(Int32, String)
    case pipe(Int32)

    public var errorDescription: String? {
        switch self {
        case .spawn(let code, let path):
            return "Could not start \(path): \(String(cString: strerror(code)))"
        case .pipe(let code):
            return "Could not make a pipe: \(String(cString: strerror(code)))"
        }
    }
}

private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var handler: (@Sendable (String) -> Void)?

    init(handler: @escaping @Sendable (String) -> Void) {
        self.handler = handler
    }

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        var lines: [String] = []
        while let newline = data.firstIndex(of: 0x0A) {
            let lineData = data[..<newline]
            data.removeSubrange(...newline)
            lines.append(String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
        }
        let callback = handler
        lock.unlock()
        for line in lines { callback?(line) }
    }

    func finish() {
        lock.lock()
        let rest = data
        data.removeAll()
        let callback = handler
        handler = nil
        lock.unlock()
        if !rest.isEmpty {
            callback?(String(decoding: rest, as: UTF8.self).trimmingCharacters(in: .newlines))
        }
    }
}

public final class ChildProcess: @unchecked Sendable {
    public let pid: pid_t
    private let stdoutHandle: FileHandle?
    private let stderrHandle: FileHandle?
    private let stdoutBuffer: LineBuffer?
    private let stderrBuffer: LineBuffer?
    private var terminated = false

    private init(pid: pid_t, stdoutHandle: FileHandle?, stderrHandle: FileHandle?, stdoutBuffer: LineBuffer?, stderrBuffer: LineBuffer?) {
        self.pid = pid
        self.stdoutHandle = stdoutHandle
        self.stderrHandle = stderrHandle
        self.stdoutBuffer = stdoutBuffer
        self.stderrBuffer = stderrBuffer
    }

    public static func spawn(
        executable: URL,
        arguments: [String],
        environment: [String: String] = [:],
        currentDirectory: URL? = nil
    ) throws -> ChildProcess {
        var stdoutFD: [Int32] = [-1, -1]
        var stderrFD: [Int32] = [-1, -1]
        guard pipe(&stdoutFD) == 0 else { throw ChildProcessError.pipe(errno) }
        guard pipe(&stderrFD) == 0 else {
            close(stdoutFD[0])
            close(stdoutFD[1])
            throw ChildProcessError.pipe(errno)
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, stdoutFD[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, stderrFD[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&actions, stdoutFD[0])
        posix_spawn_file_actions_addclose(&actions, stderrFD[0])
        posix_spawn_file_actions_addclose(&actions, stdoutFD[1])
        posix_spawn_file_actions_addclose(&actions, stderrFD[1])
        if let currentDirectory {
            posix_spawn_file_actions_addchdir(&actions, currentDirectory.path)
        }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)

        let fullEnvironment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        var childPID: pid_t = 0
        let spawnResult: Int32 = withCStringArray([executable.path] + arguments) { argv in
            withCStringArray(fullEnvironment.map { "\($0.key)=\($0.value)" }.sorted()) { envp in
                executable.path.withCString { path in
                    posix_spawn(&childPID, path, &actions, &attributes, argv, envp)
                }
            }
        }

        close(stdoutFD[1])
        close(stderrFD[1])
        guard spawnResult == 0 else {
            close(stdoutFD[0])
            close(stderrFD[0])
            throw ChildProcessError.spawn(spawnResult, executable.path)
        }

        let out = FileHandle(fileDescriptor: stdoutFD[0], closeOnDealloc: true)
        let err = FileHandle(fileDescriptor: stderrFD[0], closeOnDealloc: true)
        return ChildProcess(pid: childPID, stdoutHandle: out, stderrHandle: err, stdoutBuffer: nil, stderrBuffer: nil)
    }

    public func readStdoutLines(_ handler: @escaping @Sendable (String) -> Void) {
        read(handle: stdoutHandle, handler: handler)
    }

    public func readStderrLines(_ handler: @escaping @Sendable (String) -> Void) {
        read(handle: stderrHandle, handler: handler)
    }

    private func read(handle: FileHandle?, handler: @escaping @Sendable (String) -> Void) {
        guard let handle else { return }
        let buffer = LineBuffer(handler: handler)
        handle.readabilityHandler = { file in
            let data = file.availableData
            if data.isEmpty {
                file.readabilityHandler = nil
                buffer.finish()
            } else {
                buffer.append(data)
            }
        }
    }

    public func wait() async -> ProcessExit {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var status: Int32 = 0
                var result: pid_t
                repeat {
                    result = waitpid(self.pid, &status, 0)
                } while result == -1 && errno == EINTR

                if result == -1 {
                    continuation.resume(returning: ProcessExit(code: -1, signal: nil))
                    return
                }
                let termSignal = status & 0x7F
                if termSignal == 0 {
                    continuation.resume(returning: ProcessExit(code: (status >> 8) & 0xFF, signal: nil))
                } else if termSignal != 0x7F {
                    continuation.resume(returning: ProcessExit(code: 128 + termSignal, signal: termSignal))
                } else {
                    continuation.resume(returning: ProcessExit(code: -1, signal: nil))
                }
            }
        }
    }

    public func terminate(signal: Int32 = SIGTERM) {
        guard !terminated else { return }
        terminated = true
        kill(-pid, signal)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
            if kill(-self.pid, 0) == 0 {
                kill(-self.pid, SIGKILL)
            }
        }
    }

    public func forceTerminate() {
        kill(-pid, SIGKILL)
    }

    public static func run(
        executable: URL,
        arguments: [String],
        environment: [String: String] = [:],
        currentDirectory: URL? = nil
    ) async throws -> CommandResult {
        let process = try spawn(
            executable: executable,
            arguments: arguments,
            environment: environment,
            currentDirectory: currentDirectory
        )
        let stdout = OutputCollector()
        let stderr = OutputCollector()
        process.readStdoutLines { stdout.append($0) }
        process.readStderrLines { stderr.append($0) }
        let exit = await process.wait()
        try? await Task.sleep(for: .milliseconds(40))
        return CommandResult(exit: exit, stdout: stdout.text, stderr: stderr.text)
    }

    private static func withCStringArray<T>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>?) throws -> T) rethrows -> T {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        pointers.append(nil)
        defer {
            for pointer in pointers where pointer != nil {
                free(pointer)
            }
        }
        return try pointers.withUnsafeBufferPointer { buffer in
            try body(buffer.baseAddress)
        }
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}
