import AppKit
import NXShellCore

final class KeyboardMonitor {
    private var monitor: Any?

    deinit {
        stop()
    }

    func start(controller: ControllerHub) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                return event
            }
            if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                return event
            }
            guard let input = Self.map(event) else { return event }
            Task { @MainActor in
                controller.send(input)
            }
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private static func map(_ event: NSEvent) -> ConsoleInput? {
        switch event.keyCode {
        case 126: return .up
        case 125: return .down
        case 123: return .left
        case 124: return .right
        case 36, 76, 49: return .confirm
        case 53: return .back
        case 48: return .menu
        case 33: return .pageUp
        case 30: return .pageDown
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "x": return .secondary
        case "y": return .tertiary
        case "m": return .menu
        case "o": return .options
        case "[": return .pageUp
        case "]": return .pageDown
        case "c": return .captureScreenshot
        case "v": return .captureClip
        default: return nil
        }
    }
}
