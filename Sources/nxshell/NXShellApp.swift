import NXShellCore
import SwiftUI

@main
struct NXShellApp: App {
    @StateObject private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            ConsoleRootView()
                .environmentObject(app)
                .environmentObject(app.settings)
                .environmentObject(app.library)
                .environmentObject(app.metadata)
                .environmentObject(app.playtime)
                .environmentObject(app.gameConfig)
                .environmentObject(app.builds)
                .environmentObject(app.controller)
                .environmentObject(app.audio)
                .environmentObject(app.display)
                .environmentObject(app.media)
                .environmentObject(app.capture)
                .environmentObject(app.system)
                .environmentObject(app.diagnostics)
                .task { await app.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1600, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Console") {
                Button("Library") { app.section = .library }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Builds") { app.section = .builds }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Media") { app.section = .media }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Settings") { app.section = .settings }
                    .keyboardShortcut("4", modifiers: .command)
                Divider()
                Button("Close Running Game") { app.terminateGame() }
                    .disabled(!app.isGameRunning)
            }
        }
    }
}
