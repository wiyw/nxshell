import Foundation

public struct BuildProgress: Equatable, Sendable {
    public let stage: Int
    public let stages: Int
    public let name: String
    public let step: String
    public let stageFraction: Double?
    public let eta: Double?
    public let count: String?
    public let note: String?
    public let finished: Bool

    public var title: String { step.isEmpty ? name : "\(name) · \(step)" }
    public var percent: Int? { finished ? 100 : stageFraction.map { Int(($0 * 100).rounded()) } }

    public var fraction: Double {
        let within = finished ? 1 : stageFraction ?? 0
        return min(1, max(0, (Double(stage - 1) + within) / Double(max(stages, 1))))
    }

    public var isLastStageDone: Bool { finished && stage == stages }

    public var summary: String {
        var parts = ["\(stage)/\(stages) \(title)"]
        if !finished {
            if let count { parts.append(count) }
            if let note { parts.append(note) }
            if let percent { parts.append("\(percent)%") }
            if let eta { parts.append("\(Self.duration(eta)) left") }
        }
        return parts.joined(separator: " · ")
    }

    public static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

public struct BuildGameInfo: Equatable, Sendable {
    public var titleID: String?
    public var name: String?
    public var version: String?
    public var bundleID: String?
    public var output: String?
    public var buildFolder: String?
    public var icon: String?
}

public struct BuildOutputReader {
    public private(set) var progress: BuildProgress?
    public private(set) var warnings: [String] = []
    public private(set) var game = BuildGameInfo()
    public private(set) var sawStage = false
    public private(set) var lastErrorMessage: String?
    public private(set) var shadersStaleReason: String?

    private var stage = 0
    private var stages = 0
    private var name = ""
    private var step = ""
    private var stageFraction: Double?
    private var eta: Double?
    private var count: String?
    private var note: String?
    private var lastBeat: Double?
    private var lastBeatText: String?
    private static let beatInterval = 30.0

    public init() {}

    public mutating func read(_ line: String) -> [String] {
        guard line.hasPrefix(#"{"ev": "#), let data = line.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let kind = object["ev"] as? String
        else { return [line] }
        let time = Self.number(object["t"], max: 1e11)
        let clock = time.map(Self.clock) ?? ""
        let k = Self.integer(object["k"]) ?? stage
        switch kind {
        case "stage":
            sawStage = true
            stage = k
            stages = Self.integer(object["n"]) ?? stages
            name = Self.text(object["name"]) ?? ""
            step = Self.text(object["step"]) ?? ""
            restartStep()
            publish(finished: false)
            return ["\(clock)[\(stage)/\(stages)] \(title) …"]
        case "step":
            step = Self.text(object["step"]) ?? ""
            restartStep()
            publish(finished: false)
            return ["\(clock)[\(stage)/\(stages)] \(title) …"]
        case "progress":
            step = Self.text(object["step"]) ?? step
            stageFraction = Self.number(object["frac"], max: 1)
            eta = Self.number(object["eta"], max: 1e7)
            count = Self.count(
                done: Self.number(object["done"], max: 1e18),
                total: Self.number(object["total"], max: 1e18),
                unit: Self.text(object["unit"]) ?? "",
                estimate: object["est"] as? Bool ?? false
            )
            note = Self.text(object["note"]).flatMap { $0.isEmpty ? nil : $0 }
            publish(finished: false)
            return beat(at: time, elapsed: Self.number(object["elapsed"], max: 1e7))
        case "stage_end":
            let ok = object["ok"] as? Bool ?? true
            let elapsed = Self.number(object["elapsed"], max: 1e7).map { " (\(BuildProgress.duration($0)))" } ?? ""
            let summary = Self.text(object["summary"]).flatMap { $0.isEmpty ? nil : ": \($0)" } ?? ""
            let ended = Self.text(object["name"]) ?? name
            let warned = ok && object["warn"] as? Bool == true
            if warned { warnings.append(ended) }
            step = ""
            restartStep()
            publish(finished: ok)
            let line = "\(clock)\(warned ? "⚠" : ok ? "✓" : "✗") [\(k)/\(stages)] \(ended)\(elapsed)\(summary)"
            return [line]
        case "shaders_stale":
            shadersStaleReason = Self.text(object["reason"])
            return []
        case "game":
            game.titleID = Self.text(object["title_id"])
            game.name = Self.text(object["name"])
            game.version = Self.text(object["version"])
            game.bundleID = Self.text(object["bundle_id"])
            game.output = Self.text(object["out"])
            game.buildFolder = Self.text(object["build"])
            game.icon = Self.text(object["icon"])
            return ["\(clock)Game: \(game.name ?? game.titleID ?? "unknown") \(game.version ?? "")".trimmingCharacters(in: .whitespaces)]
        case "say":
            guard let message = object["msg"] as? String else { return [] }
            let lines = message.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for line in lines where line.hasPrefix("[RED] ") {
                lastErrorMessage = String(line.dropFirst(6))
            }
            return lines
        default:
            return []
        }
    }

    public mutating func finish(exit: ProcessExit) {
        if !exit.succeeded, lastErrorMessage == nil {
            lastErrorMessage = exit.summary
        }
    }

    private var title: String { step.isEmpty ? name : "\(name) · \(step)" }

    private mutating func restartStep() {
        stageFraction = nil
        eta = nil
        count = nil
        note = nil
        lastBeat = nil
        lastBeatText = nil
    }

    private mutating func publish(finished: Bool) {
        guard stage > 0 else { return }
        progress = BuildProgress(
            stage: stage,
            stages: max(stages, stage),
            name: name,
            step: step,
            stageFraction: stageFraction,
            eta: eta,
            count: count,
            note: note,
            finished: finished
        )
    }

    private mutating func beat(at time: Double?, elapsed: Double?) -> [String] {
        guard let time else { return [] }
        guard let last = lastBeat else {
            lastBeat = time
            return []
        }
        guard time - last >= Self.beatInterval else { return [] }
        var parts: [String] = []
        if let percent = stageFraction.map({ Int(($0 * 100).rounded()) }) {
            parts.append("\(percent)%")
        }
        if let count { parts.append(count) }
        if let note { parts.append(note) }
        let state = parts.joined(separator: ", ")
        guard !state.isEmpty, state != lastBeatText else { return [] }
        lastBeat = time
        lastBeatText = state
        if let elapsed {
            parts.append(BuildProgress.duration(elapsed) + (eta.map { " · ETA \(BuildProgress.duration($0))" } ?? ""))
        }
        return ["[\(stage)/\(stages)] \(title): \(parts.joined(separator: ", "))"]
    }

    static func number(_ value: Any?, max: Double) -> Double? {
        guard let value, CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(),
            let number = (value as? NSNumber)?.doubleValue,
            number.isFinite, number >= 0, number <= max
        else { return nil }
        return number
    }

    static func integer(_ value: Any?) -> Int? {
        number(value, max: 10_000).flatMap { $0 == $0.rounded() ? Int($0) : nil }
    }

    static func text(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let line = String(
            text.unicodeScalars.map {
                CharacterSet.controlCharacters.contains($0) ? " " : Character($0)
            }
        ).trimmingCharacters(in: .whitespaces)
        return line.count > 120 ? String(line.prefix(119)) + "…" : line
    }

    static func count(done: Double?, total: Double?, unit: String, estimate: Bool) -> String? {
        guard let done else { return nil }
        let tilde = estimate ? "~" : ""
        if unit == "B" {
            let scale = byteScale(total ?? done)
            let doneText = String(format: "%.1f", done / scale.divisor)
            guard let total, total > 0 else { return "\(doneText) \(scale.unit)" }
            return "\(doneText)/\(tilde)\(String(format: "%.1f", total / scale.divisor)) \(scale.unit)"
        }
        let suffix = unit.isEmpty ? "" : " \(unit)"
        guard let total, total > 0 else { return grouped(done) + suffix }
        return "\(grouped(done))/\(tilde)\(grouped(total))\(suffix)"
    }

    private static func grouped(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    private static func byteScale(_ bytes: Double) -> (unit: String, divisor: Double) {
        if bytes >= 1_073_741_824 { return ("GB", 1_073_741_824) }
        if bytes >= 1_048_576 { return ("MB", 1_048_576) }
        return ("KB", 1024)
    }

    static func clock(_ time: Double) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return "[\(formatter.string(from: Date(timeIntervalSince1970: time)))] "
    }
}
