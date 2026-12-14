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
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
        let isFullscreen = window.styleMask.contains(.fullScreen)
        if preferExternalDisplay, !isFullscreen, let screen = Self.externalScreen() {
            window.setFrame(screen.visibleFrame, display: true)
        }
        guard coordinator.lastFullscreen != fullscreen else { return }
        coordinator.lastFullscreen = fullscreen
        guard fullscreen != isFullscreen else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak window] in
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak window] in
                guard let window, !window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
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
