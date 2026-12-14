import Combine
import CoreHaptics
import Foundation
import GameController

public enum ConsoleInput: String, Equatable, Sendable {
    case up
    case down
    case left
    case right
    case confirm
    case back
    case secondary
    case tertiary
    case menu
    case options
    case pageUp
    case pageDown
    case captureScreenshot
    case captureClip
    case exitChord
    case homeHeld
}

public struct PadInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let playerNumber: Int
    public let batteryPercent: Int?
    public let charging: Bool
    public let symbol: String

    public var batteryText: String? {
        guard let batteryPercent else { return nil }
        return charging ? "\(batteryPercent)% · charging" : "\(batteryPercent)%"
    }
}

public struct ControllerGlyphs: Equatable, Sendable {
    public var confirm = "a.circle.fill"
    public var back = "b.circle.fill"
    public var secondary = "x.circle.fill"
    public var tertiary = "y.circle.fill"
    public var menu = "line.3.horizontal.circle.fill"
    public var options = "ellipsis.circle.fill"
    public var pageUp = "l1.rectangle.roundedbottom.fill"
    public var pageDown = "r1.rectangle.roundedbottom.fill"
}

@MainActor
public final class ControllerHub: ObservableObject {
    @Published public private(set) var pads: [PadInfo] = []
    @Published public private(set) var glyphs = ControllerGlyphs()
    @Published public private(set) var screenStack: [String] = []
    @Published public private(set) var started = false
    @Published public var faceButtonSwap = false
    @Published public var hapticsEnabled = true
    @Published public private(set) var recentInputs: [String] = []

    public let inputs = PassthroughSubject<ConsoleInput, Never>()

    private var controllers: [String: GCController] = [:]
    private var hapticEngines: [String: CHHapticEngine] = [:]
    private var observers: [NSObjectProtocol] = []
    private var repeatTask: Task<Void, Never>?
    private var activeDirection: ConsoleInput?
    private var chordTask: Task<Void, Never>?
    private var homeTask: Task<Void, Never>?
    private var captureTasks: [String: Task<Void, Never>] = [:]
    private var captureLongFired: Set<String> = []
    private var batteryTask: Task<Void, Never>?
    private let deadzone: Float = 0.42

    public init() {}

    deinit {
        repeatTask?.cancel()
        chordTask?.cancel()
        homeTask?.cancel()
        batteryTask?.cancel()
        for task in captureTasks.values { task.cancel() }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    public var primaryPad: PadInfo? { pads.first }

    public func start() {
        guard !started else { return }
        started = true
        GCController.shouldMonitorBackgroundEvents = true
        observers.append(
            NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
                guard let controller = note.object as? GCController else { return }
                Task { @MainActor in self?.attach(controller) }
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.rebuildControllers() }
            }
        )
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        rebuildControllers()
        batteryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled else { return }
                self.refreshPads()
            }
        }
    }

    public func stop() {
        guard started else { return }
        started = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        repeatTask?.cancel()
        repeatTask = nil
        activeDirection = nil
        chordTask?.cancel()
        homeTask?.cancel()
        batteryTask?.cancel()
        batteryTask = nil
        for task in captureTasks.values { task.cancel() }
        captureTasks = [:]
        for controller in controllers.values {
            controller.extendedGamepad?.valueChangedHandler = nil
        }
        controllers = [:]
        hapticEngines = [:]
        pads = []
        NotificationCenter.default.post(name: .nxshellResetFocus, object: nil)
    }

    public func pushScreen(_ id: String) {
        screenStack.append(id)
    }

    public func popScreen(_ id: String) {
        if let index = screenStack.lastIndex(of: id) {
            screenStack.remove(at: index)
        }
    }

    public func isTopScreen(_ id: String) -> Bool {
        screenStack.last == id
    }

    public func movePad(_ id: String, by delta: Int) {
        let sorted = pads
        guard let index = sorted.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + delta, 0), sorted.count - 1)
        guard target != index else { return }
        let a = controllers[sorted[index].id]
        let b = controllers[sorted[target].id]
        let slotA = a?.playerIndex
        let slotB = b?.playerIndex
        a?.playerIndex = slotB ?? .indexUnset
        b?.playerIndex = slotA ?? .indexUnset
        normalizePlayerIndices()
        refreshPads()
    }

    public func send(_ input: ConsoleInput) {
        emit(input, primary: true)
    }

    public func rumble(intensity: Float = 0.45, sharpness: Float = 0.5) {
        guard hapticsEnabled, let pad = pads.first, let engine = hapticEngines[pad.id] else { return }
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ],
            relativeTime: 0
        )
        guard let pattern = try? CHHapticPattern(events: [event], parameters: []),
            let player = try? engine.makePlayer(with: pattern)
        else { return }
        try? engine.start()
        try? player.start(atTime: CHHapticTimeImmediate)
    }

    private func attach(_ controller: GCController) {
        let id = padID(controller)
        controllers[id] = controller
        if let haptics = controller.haptics, let engine = haptics.createEngine(withLocality: .default) {
            hapticEngines[id] = engine
        }
        if let pad = controller.extendedGamepad {
            pad.valueChangedHandler = { [weak self, weak controller] changedPad, element in
                guard let controller else { return }
                Task { @MainActor in
                    self?.handle(pad: changedPad, controller: controller, element: element)
                }
            }
        }
        if let share = controller.physicalInputProfile.buttons[GCInputButtonShare] {
            share.pressedChangedHandler = { [weak self, weak controller] button, _, pressed in
                guard let controller else { return }
                Task { @MainActor in
                    self?.handleCapture(controller: controller, pressed: pressed)
                }
            }
        }
        normalizePlayerIndices()
        refreshPads()
    }

    private func rebuildControllers() {
        let live = GCController.controllers()
        var next: [String: GCController] = [:]
        for controller in live {
            let id = padID(controller)
            next[id] = controllers[id] ?? controller
            if controllers[id] == nil {
                attach(controller)
            }
        }
        for (id, controller) in controllers where next[id] == nil {
            controller.extendedGamepad?.valueChangedHandler = nil
            controller.physicalInputProfile.buttons[GCInputButtonShare]?.pressedChangedHandler = nil
            hapticEngines[id] = nil
        }
        controllers = next
        normalizePlayerIndices()
        refreshPads()
    }

    private func normalizePlayerIndices() {
        let slots: [GCControllerPlayerIndex] = [.index1, .index2, .index3, .index4]
        let ordered = controllers.values.sorted {
            let a = $0.playerIndex == .indexUnset ? 99 : Int($0.playerIndex.rawValue)
            let b = $1.playerIndex == .indexUnset ? 99 : Int($1.playerIndex.rawValue)
            if a != b { return a < b }
            return ($0.vendorName ?? "") < ($1.vendorName ?? "")
        }
        var used = Set<GCControllerPlayerIndex>()
        var waiting: [GCController] = []
        for controller in ordered {
            if slots.contains(controller.playerIndex), !used.contains(controller.playerIndex) {
                used.insert(controller.playerIndex)
            } else {
                waiting.append(controller)
            }
        }
        for controller in waiting {
            if let slot = slots.first(where: { !used.contains($0) }) {
                controller.playerIndex = slot
                used.insert(slot)
            } else {
                controller.playerIndex = .indexUnset
            }
        }
    }

    private func refreshPads() {
        let all = controllers.values.filter { $0.extendedGamepad != nil }
        pads = all.map { controller in
            let battery = controller.battery
            let percent = battery.flatMap {
                $0.batteryState == .unknown ? nil : max(0, min(100, Int(($0.batteryLevel * 100).rounded())))
            }
            let charging = battery?.batteryState == .charging || battery?.batteryState == .full
            let number = controller.playerIndex == .indexUnset ? 99 : Int(controller.playerIndex.rawValue) + 1
            return PadInfo(
                id: padID(controller),
                name: controller.vendorName ?? controller.productCategory,
                playerNumber: number,
                batteryPercent: percent,
                charging: charging,
                symbol: symbol(for: controller)
            )
        }.sorted { $0.playerNumber < $1.playerNumber }
        if let primary = controllers[pads.first?.id ?? ""]?.extendedGamepad {
            glyphs = ControllerGlyphs(
                confirm: primary.buttonA.sfSymbolsName ?? "a.circle.fill",
                back: primary.buttonB.sfSymbolsName ?? "b.circle.fill",
                secondary: primary.buttonX.sfSymbolsName ?? "x.circle.fill",
                tertiary: primary.buttonY.sfSymbolsName ?? "y.circle.fill",
                menu: primary.buttonMenu.sfSymbolsName ?? "line.3.horizontal.circle.fill",
                options: primary.buttonOptions?.sfSymbolsName ?? "ellipsis.circle.fill",
                pageUp: primary.leftShoulder.sfSymbolsName ?? "l1.rectangle.roundedbottom.fill",
                pageDown: primary.rightShoulder.sfSymbolsName ?? "r1.rectangle.roundedbottom.fill"
            )
        } else {
            glyphs = ControllerGlyphs()
        }
    }

    private func handle(pad: GCExtendedGamepad, controller: GCController, element: GCControllerElement) {
        let primary = pads.first?.id == padID(controller)
        if isDirectionElement(element, in: pad) {
            if primary { refreshDirection() }
            return
        }
        if element === pad.buttonA, pad.buttonA.isPressed { emit(.confirm, primary: primary) }
        if element === pad.buttonB, pad.buttonB.isPressed { emit(.back, primary: primary) }
        if element === pad.buttonX, pad.buttonX.isPressed { emit(.secondary, primary: primary) }
        if element === pad.buttonY, pad.buttonY.isPressed { emit(.tertiary, primary: primary) }
        if element === pad.leftShoulder, pad.leftShoulder.isPressed { emit(.pageUp, primary: primary) }
        if element === pad.rightShoulder, pad.rightShoulder.isPressed { emit(.pageDown, primary: primary) }
        if element === pad.leftTrigger, pad.leftTrigger.isPressed { emit(.pageUp, primary: primary) }
        if element === pad.rightTrigger, pad.rightTrigger.isPressed { emit(.pageDown, primary: primary) }
        if element === pad.buttonMenu || element === pad.buttonOptions || element === pad.buttonHome {
            updateChords(controller: controller)
            if pad.buttonMenu.isPressed { emit(.menu, primary: primary) }
            if pad.buttonOptions?.isPressed == true { emit(.options, primary: primary) }
            if pad.buttonHome?.isPressed == true { startHomeHold() } else { homeTask?.cancel(); homeTask = nil }
        }
    }

    private func isDirectionElement(_ element: GCControllerElement, in pad: GCExtendedGamepad) -> Bool {
        element === pad.dpad.up || element === pad.dpad.down || element === pad.dpad.left || element === pad.dpad.right
            || element === pad.leftThumbstick.up || element === pad.leftThumbstick.down
            || element === pad.leftThumbstick.left || element === pad.leftThumbstick.right
    }

    private func direction(pad: GCExtendedGamepad) -> ConsoleInput? {
        if pad.dpad.up.isPressed { return .up }
        if pad.dpad.down.isPressed { return .down }
        if pad.dpad.left.isPressed { return .left }
        if pad.dpad.right.isPressed { return .right }
        let x = pad.leftThumbstick.xAxis.value
        let y = pad.leftThumbstick.yAxis.value
        guard abs(x) > deadzone || abs(y) > deadzone else { return nil }
        if abs(y) >= abs(x) { return y > 0 ? .up : .down }
        return x > 0 ? .right : .left
    }

    private func refreshDirection() {
        guard let pad = pads.first.flatMap({ controllers[$0.id]?.extendedGamepad }) else {
            stopRepeat()
            return
        }
        let next = direction(pad: pad)
        guard next != activeDirection else { return }
        activeDirection = next
        repeatTask?.cancel()
        repeatTask = nil
        guard let next else { return }
        emit(next, primary: true)
        repeatTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(360))
            while !Task.isCancelled {
                guard let self, self.activeDirection == next else { return }
                self.emit(next, primary: true)
                try? await Task.sleep(for: .milliseconds(115))
            }
        }
    }

    private func stopRepeat() {
        activeDirection = nil
        repeatTask?.cancel()
        repeatTask = nil
    }

    private func updateChords(controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        let both = pad.buttonMenu.isPressed && pad.buttonOptions?.isPressed == true
        if both {
            guard chordTask == nil else { return }
            chordTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard let self, !Task.isCancelled else { return }
                guard let current = self.controllers[self.padID(controller)]?.extendedGamepad,
                    current.buttonMenu.isPressed, current.buttonOptions?.isPressed == true
                else { return }
                self.emit(.exitChord, primary: false)
            }
        } else {
            chordTask?.cancel()
            chordTask = nil
        }
    }

    private func startHomeHold() {
        guard homeTask == nil else { return }
        homeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.emit(.homeHeld, primary: false)
        }
    }

    private func handleCapture(controller: GCController, pressed: Bool) {
        let id = padID(controller)
        if pressed {
            captureLongFired.remove(id)
            captureTasks[id]?.cancel()
            captureTasks[id] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(650))
                guard let self, !Task.isCancelled else { return }
                self.captureLongFired.insert(id)
                self.emit(.captureClip, primary: false)
            }
        } else {
            captureTasks[id]?.cancel()
            captureTasks[id] = nil
            if !captureLongFired.contains(id) {
                emit(.captureScreenshot, primary: false)
            }
            captureLongFired.remove(id)
        }
    }

    private func emit(_ raw: ConsoleInput, primary: Bool) {
        guard primary || raw == .exitChord || raw == .homeHeld || raw == .captureScreenshot || raw == .captureClip else { return }
        let input: ConsoleInput
        if faceButtonSwap {
            switch raw {
            case .confirm: input = .back
            case .back: input = .confirm
            case .secondary: input = .tertiary
            case .tertiary: input = .secondary
            default: input = raw
            }
        } else {
            input = raw
        }
        recentInputs.append(input.rawValue)
        if recentInputs.count > 12 { recentInputs.removeFirst(recentInputs.count - 12) }
        inputs.send(input)
        if input != .captureScreenshot, input != .captureClip, input != .exitChord, input != .homeHeld {
            rumble(intensity: 0.25, sharpness: input == .confirm ? 0.7 : 0.35)
        }
    }

    private func padID(_ controller: GCController) -> String {
        "\(controller.vendorName ?? "controller")-\(ObjectIdentifier(controller).hashValue)"
    }

    private func symbol(for controller: GCController) -> String {
        let category = controller.productCategory.lowercased()
        if category.contains("xbox") { return "xbox.logo" }
        if category.contains("playstation") || category.contains("dualshock") || category.contains("dualsense") { return "playstation.logo" }
        if category.contains("switch") || category.contains("joy") { return "switch.2" }
        return "gamecontroller.fill"
    }
}

public extension Notification.Name {
    static let nxshellResetFocus = Notification.Name("nxshell.resetFocus")
}
