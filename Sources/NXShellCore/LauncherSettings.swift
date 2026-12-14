import Foundation

public struct LauncherSetting: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case choice([Option])
        case range(min: Double, max: Double, step: Double)
        case toggle(on: String, off: String)
    }

    public struct Option: Equatable, Sendable, Hashable {
        public let value: String
        public let label: String

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    public struct Needs: Equatable, Sendable {
        public let env: String
        public let value: String
    }

    public let env: String
    public let kind: Kind
    public let section: String
    public let label: String
    public let note: String
    public let defaultValue: String
    public let isBasic: Bool
    public let needs: Needs?

    public var id: String { env }

    public var values: [String] {
        switch kind {
        case .choice(let options):
            return options.map(\.value)
        case .toggle(let on, let off):
            return [on, off]
        case .range(let min, let max, let step):
            guard step > 0 else { return [] }
            let count = Int(((max - min) / step).rounded(.down))
            guard count < 1000 else { return [] }
            return (0...count).map { Self.number(min + Double($0) * step, step: step) }
        }
    }

    public func accepts(_ value: String) -> Bool {
        switch kind {
        case .choice(let options):
            return options.contains { $0.value == value }
        case .toggle(let on, let off):
            return value == on || value == off
        case .range(let min, let max, _):
            guard let number = Double(value), number.isFinite else { return false }
            return number >= min - 1e-9 && number <= max + 1e-9
        }
    }

    public func same(_ lhs: String, _ rhs: String) -> Bool {
        guard case .range = kind, let a = Double(lhs), let b = Double(rhs) else { return lhs == rhs }
        return abs(a - b) < 1e-9
    }

    public func title(for value: String) -> String {
        switch kind {
        case .choice(let options):
            return options.first { $0.value == value }?.label ?? value
        case .toggle(let on, _):
            return value == on ? "On" : "Off"
        case .range:
            guard let number = Double(value) else { return value }
            return "\(Int((number * 100).rounded()))%"
        }
    }

    public func nextValue(after value: String, direction: Int) -> String {
        let all = values
        guard !all.isEmpty else { return value }
        guard let index = all.firstIndex(where: { same($0, value) }) else {
            return direction >= 0 ? all[0] : all[all.count - 1]
        }
        let next = (index + direction + all.count) % all.count
        return all[next]
    }

    public static func number(_ value: Double, step: Double) -> String {
        var decimals = 1
        while decimals < 4,
            abs(step * pow(10, Double(decimals)) - (step * pow(10, Double(decimals))).rounded()) > 1e-6
        {
            decimals += 1
        }
        return String(format: "%.\(decimals)f", value)
    }
}

public struct LauncherSettings: Equatable, Sendable {
    public let titleID: String?
    public let settings: [LauncherSetting]

    public subscript(env: String) -> LauncherSetting? {
        settings.first { $0.env == env }
    }

    public var sections: [String] {
        var seen = Set<String>()
        return settings.compactMap { seen.insert($0.section).inserted ? $0.section : nil }
    }

    public static func read(_ file: URL) -> LauncherSettings? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return parse(data)
    }

    public static func parse(_ data: Data) -> LauncherSettings? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rows = object["settings"] as? [Any]
        else { return nil }
        if let schema = object["schema"], (schema as? Int).map({ $0 < 1 }) ?? true { return nil }
        var seen = Set<String>()
        let settings = rows.compactMap { row -> LauncherSetting? in
            guard let dictionary = row as? [String: Any] else { return nil }
            return setting(dictionary)
        }.filter { seen.insert($0.env).inserted }
        return LauncherSettings(titleID: object["game"] as? String, settings: settings)
    }

    private static func setting(_ row: [String: Any]) -> LauncherSetting? {
        guard let env = row["env"] as? String,
            isValidEnvironmentName(env),
            let label = text(row["label"]), !label.isEmpty,
            let defaultValue = row["default"] as? String
        else { return nil }
        let kind: LauncherSetting.Kind
        switch row["kind"] as? String {
        case "choice":
            guard let raw = row["options"] as? [Any] else { return nil }
            let options = raw.compactMap { item -> LauncherSetting.Option? in
                guard let pair = item as? [Any], pair.count == 2,
                    let value = pair[0] as? String,
                    let title = text(pair[1])
                else { return nil }
                return LauncherSetting.Option(value: value, label: title.isEmpty ? value : title)
            }
            guard !options.isEmpty else { return nil }
            kind = .choice(options)
        case "range":
            guard let min = number(row["min"]), let max = number(row["max"]),
                let step = number(row["step"]), min <= max, step > 0
            else { return nil }
            kind = .range(min: min, max: max, step: step)
        case "toggle":
            guard let on = row["on"] as? String, let off = row["off"] as? String, on != off else {
                return nil
            }
            kind = .toggle(on: on, off: off)
        default:
            return nil
        }
        let needs = (row["needs"] as? String).flatMap { needs -> LauncherSetting.Needs? in
            let parts = needs.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 && !parts[0].isEmpty
                ? LauncherSetting.Needs(env: parts[0], value: parts[1]) : nil
        }
        let setting = LauncherSetting(
            env: env,
            kind: kind,
            section: text(row["section"]).flatMap { $0.isEmpty ? nil : $0 } ?? "Game",
            label: label,
            note: text(row["note"]) ?? "",
            defaultValue: defaultValue,
            isBasic: row["level"] as? String == "basic",
            needs: needs
        )
        return setting.accepts(defaultValue) ? setting : nil
    }

    private static func isValidEnvironmentName(_ name: String) -> Bool {
        guard let first = name.first, first.isUppercase, name.count <= 64 else { return false }
        return name.allSatisfy { $0.isUppercase || $0.isNumber || $0 == "_" }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value, CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(),
            let number = (value as? NSNumber)?.doubleValue,
            number.isFinite
        else { return nil }
        return number
    }

    private static func text(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let line = String(
            text.unicodeScalars.map {
                CharacterSet.controlCharacters.contains($0) ? " " : Character($0)
            }
        ).trimmingCharacters(in: .whitespaces)
        return line.count > 200 ? String(line.prefix(199)) + "…" : line
    }
}
