import Combine
import CoreGraphics
import Foundation

public struct DisplayModeInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let refreshRate: Double
    public let isCurrent: Bool

    public var isHiDPI: Bool { pixelWidth > width }
    public var resolutionText: String { "\(width) × \(height)" }
    public var refreshText: String { refreshRate > 0 ? "\(Int(refreshRate.rounded())) Hz" : "Default" }
    public var title: String { "\(resolutionText) · \(refreshText)\(isHiDPI ? " · HiDPI" : "")" }
}

public struct DisplayInfo: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let name: String
    public let isBuiltIn: Bool
    public let isMain: Bool
    public let width: Int
    public let height: Int
    public let refreshRate: Double
    public let modes: [DisplayModeInfo]

    public var isExternal: Bool { !isBuiltIn }
    public var currentMode: DisplayModeInfo? { modes.first(where: \.isCurrent) }
    public var maxRefreshRate: Double { modes.map(\.refreshRate).max() ?? refreshRate }
}

@MainActor
public final class DisplayManager: ObservableObject {
    @Published public private(set) var displays: [DisplayInfo] = []
    @Published public var lastError: String?

    private var nativeModes: [UInt32: [String: CGDisplayMode]] = [:]

    public init() {
        refresh()
    }

    public var externalDisplay: DisplayInfo? {
        displays.first(where: \.isExternal) ?? (displays.count == 1 ? displays.first : nil)
    }

    public func refresh() {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            displays = []
            return
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else {
            displays = []
            return
        }
        nativeModes = [:]
        displays = ids.prefix(Int(count)).enumerated().map { index, id in
            let current = CGDisplayCopyDisplayMode(id)
            let rawModes = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode]) ?? []
            var seen = Set<String>()
            var modes: [DisplayModeInfo] = []
            var lookup: [String: CGDisplayMode] = [:]
            for mode in rawModes {
                let key = "\(mode.width)x\(mode.height)@\(Int(mode.refreshRate.rounded()))\(mode.pixelWidth > mode.width ? "h" : "")"
                guard seen.insert(key).inserted else { continue }
                let info = DisplayModeInfo(
                    id: key,
                    width: mode.width,
                    height: mode.height,
                    pixelWidth: mode.pixelWidth,
                    pixelHeight: mode.pixelHeight,
                    refreshRate: mode.refreshRate,
                    isCurrent: current.map { Self.same($0, mode) } ?? false
                )
                modes.append(info)
                lookup[key] = mode
            }
            modes.sort {
                if $0.width != $1.width { return $0.width > $1.width }
                if $0.height != $1.height { return $0.height > $1.height }
                return $0.refreshRate > $1.refreshRate
            }
            nativeModes[id] = lookup
            return DisplayInfo(
                id: id,
                name: CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(index + 1)",
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                isMain: CGDisplayIsMain(id) != 0,
                width: current?.width ?? 0,
                height: current?.height ?? 0,
                refreshRate: current?.refreshRate ?? 0,
                modes: modes
            )
        }
        lastError = nil
    }

    public func setMode(_ mode: DisplayModeInfo, on displayID: UInt32) {
        guard let native = nativeModes[displayID]?[mode.id] else { return }
        let result = CGDisplaySetDisplayMode(displayID, native, nil)
        if result == .success {
            lastError = nil
            refresh()
        } else {
            lastError = "Could not change the display mode (error \(result.rawValue))."
        }
    }

    public func bestMode(on displayID: UInt32, lockRefreshRate: Bool) -> DisplayModeInfo? {
        guard let display = displays.first(where: { $0.id == displayID }) else { return nil }
        let current = display.currentMode
        if lockRefreshRate {
            return display.modes.filter { $0.width == current?.width && $0.height == current?.height }
                .max { $0.refreshRate < $1.refreshRate } ?? current
        }
        return display.modes.filter { $0.width == current?.width && $0.height == current?.height }
            .min { $0.refreshRate < $1.refreshRate } ?? current
    }

    private static func same(_ a: CGDisplayMode, _ b: CGDisplayMode) -> Bool {
        a.width == b.width && a.height == b.height && a.pixelWidth == b.pixelWidth
            && a.pixelHeight == b.pixelHeight && Int(a.refreshRate.rounded()) == Int(b.refreshRate.rounded())
    }
}
