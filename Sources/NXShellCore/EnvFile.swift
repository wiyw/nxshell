import Foundation

public struct EnvFile: Equatable, Sendable {
    public private(set) var lines: [String]

    public init(text: String = "") {
        lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
    }

    public init(url: URL) throws {
        self.init(text: try String(contentsOf: url, encoding: .utf8))
    }

    public var entries: [(key: String, value: String)] {
        lines.compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let index = line.firstIndex(of: "=") else { return nil }
            let key = line[..<index].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return nil }
            let value = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
            return (key, value)
        }
    }

    public func value(for key: String) -> String? {
        entries.reversed().first { $0.key == key }?.value
    }

    public mutating func set(_ key: String, _ value: String?) {
        let indexes = lines.indices.filter { index in
            let line = lines[index]
            guard let equals = line.firstIndex(of: "=") else { return false }
            return line[..<equals].trimmingCharacters(in: .whitespaces) == key
        }
        if let value {
            let replacement = "\(key)=\(value)"
            if let first = indexes.first {
                lines[first] = replacement
                for index in indexes.dropFirst().reversed() {
                    lines.remove(at: index)
                }
            } else {
                lines.append(replacement)
            }
        } else {
            for index in indexes.reversed() {
                lines.remove(at: index)
            }
        }
    }

    public var text: String {
        lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
