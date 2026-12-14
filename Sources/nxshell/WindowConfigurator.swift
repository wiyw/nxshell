import AppKit
import SwiftUI

struct WindowConfigurator: NSViewRepresentable {
    let fullscreen: Bool
    var preferExternalDisplay = false

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        WindowReaderView(fullscreen: fullscreen, preferExternalDisplay: preferExternalDisplay, coordinator: context.coordinator)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? WindowReaderView else { return }
        view.fullscreen = fullscreen
        view.preferExternalDisplay = preferExternalDisplay
        view.applyIfNeeded()
    }

    final class Coordinator {
        var lastFullscreen: Bool?
        var windowedFrame: NSRect?
    }
}

final class WindowReaderView: NSView {
    var fullscreen: Bool
    var preferExternalDisplay: Bool
    private let coordinator: WindowConfigurator.Coordinator

    init(fullscreen: Bool, preferExternalDisplay: Bool, coordinator: WindowConfigurator.Coordinator) {
        self.fullscreen = fullscreen
        self.preferExternalDisplay = preferExternalDisplay
        self.coordinator = coordinator
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyIfNeeded()
    }

    func applyIfNeeded() {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.collectionBehavior.remove(.fullScreenPrimary)
        window.collectionBehavior.insert(.fullScreenNone)
        window.backgroundColor = .black

        if fullscreen {
            if coordinator.lastFullscreen != true {
                coordinator.windowedFrame = window.frame
                coordinator.lastFullscreen = true
            }
            let screen = (preferExternalDisplay ? Self.externalScreen() : nil) ?? window.screen ?? NSScreen.main
            if let screen {
                window.setFrame(screen.frame, display: true)
            }
            window.hasShadow = false
            window.isMovableByWindowBackground = false
            NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
            window.makeKeyAndOrderFront(nil)
        } else if coordinator.lastFullscreen == true {
            coordinator.lastFullscreen = false
            NSApp.presentationOptions = []
            window.hasShadow = true
            window.isMovableByWindowBackground = true
            if let frame = coordinator.windowedFrame {
                window.setFrame(frame, display: true)
            }
        }
    }

    private static func externalScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) == 0
        }
    }
}
