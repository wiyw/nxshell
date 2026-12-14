import NXShellCore
import SwiftUI

struct ConsoleRootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var audio: AudioManager
    @EnvironmentObject private var diagnostics: DiagnosticsService

    @State private var sound = SoundFX()

    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack(alignment: .bottom) {
            BannerBackdrop(titleID: app.selectedGame?.titleID, theme: theme)
            VStack(spacing: 0) {
                topBar
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                hintBar
            }
            if let toast = app.toast {
                ToastView(toast: toast, theme: theme)
                    .padding(.bottom, 64)
            }
            if let report = diagnostics.pendingReport {
                CrashReportOverlay(report: report)
                    .environmentObject(diagnostics)
                    .environmentObject(controller)
            }
        }
        .foregroundStyle(theme.text)
        .preferredColorScheme(.dark)
        .background(WindowConfigurator(fullscreen: settings.value.fullscreen, preferExternalDisplay: settings.value.externalDisplayFullscreen))
        .onAppear {
            sound.start()
        }
        .onReceive(controller.inputs) { input in
            if settings.value.soundsEnabled, let cue = SoundFX.cue(for: input) {
                sound.play(cue)
            }
            guard isSectionTop, !app.isGameRunning else { return }
            switch input {
            case .pageUp: app.cycleSection(-1)
            case .pageDown: app.cycleSection(1)
            case .options:
                if app.section != .builds { cycleAudio() }
            case .back:
                if app.section != .library { app.section = .library }
            default: break
            }
        }
    }

    private var isSectionTop: Bool {
        guard let top = controller.screenStack.last else { return false }
        return top.hasPrefix("section-")
    }

    private var topBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                NXMark(size: 24, accent: theme.accent)
                Text("nxshell")
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.text)
            }

            HStack(spacing: 20) {
                ForEach(AppSection.allCases) { section in
                    Button {
                        app.section = section
                    } label: {
                        Text(section.title)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(app.section == section ? theme.text : theme.textMuted)
                            .padding(.vertical, 8)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(app.section == section ? theme.accent : Color.clear)
                                    .frame(height: 2)
                                    .offset(y: 4)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 16)

            HStack(spacing: 12) {
                ForEach(controller.pads.prefix(4)) { pad in
                    ControllerPadPill(pad: pad, theme: theme)
                }
            }

            Rectangle()
                .fill(theme.border)
                .frame(width: 1, height: 16)

            Button {
                cycleAudio()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: 12, weight: .medium))
                    Text(audio.current?.name ?? "System audio")
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .lineLimit(1)
                        .frame(maxWidth: 150, alignment: .leading)
                }
                .foregroundStyle(theme.textMuted)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .contextMenu {
                ForEach(audio.outputs) { output in
                    Button(output.name) { audio.select(output) }
                }
            }

            TimelineView(.periodic(from: .now, by: 15)) { context in
                Text(context.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 48, alignment: .trailing)
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 56)
    }

    @ViewBuilder
    private var content: some View {
        switch app.section {
        case .library: LibraryView()
        case .builds: BuildsView()
        case .media: MediaGalleryView()
        case .settings: SettingsView()
        }
    }

    private var hintBar: some View {
        HStack(spacing: 16) {
            HintChip(glyph: controller.glyphs.confirm, label: app.section == .library ? (app.sortedGames.isEmpty ? "Open" : "Play") : "Select", theme: theme)
            HintChip(glyph: controller.glyphs.secondary, label: app.section == .library ? "Details" : "Options", theme: theme)
            if app.section == .library {
                HintChip(glyph: controller.glyphs.tertiary, label: "Sort", theme: theme)
            }
            HintChip(glyph: controller.glyphs.pageUp, label: "Section", theme: theme)
            HintChip(glyph: controller.glyphs.options, label: app.section == .builds ? "Setup" : "Audio", theme: theme)
            HintChip(glyph: controller.glyphs.back, label: "Back", theme: theme)
            Spacer()
            if let session = app.activeSession {
                HStack(spacing: 8) {
                    Circle().fill(theme.success).frame(width: 6, height: 6)
                    Text(session.gameName)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.textSecondary)
                    Text("Exit: hold \(controller.glyphs.options) + \(controller.glyphs.menu)")
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.border).frame(height: 1)
        }
    }

    private func cycleAudio() {
        let outputs = audio.outputs
        guard !outputs.isEmpty else { return }
        let index = outputs.firstIndex(where: { $0.id == audio.defaultOutputID }) ?? -1
        let next = outputs[(index + 1) % outputs.count]
        audio.select(next)
        app.showToast("Audio: \(next.name)")
    }
}
