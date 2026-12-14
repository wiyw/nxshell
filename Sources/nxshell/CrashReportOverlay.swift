import NXShellCore
import SwiftUI

struct CrashReportOverlay: View {
    let report: CrashReport

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var diagnostics: DiagnosticsService
    @State private var index = 0
    @State private var exporting = false

    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack {
            Color.black.opacity(0.78).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(theme.danger)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(report.gameName) stopped unexpectedly")
                            .font(.system(size: 20, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.text)
                        Text("\(report.exit.summary) · \(report.date.formatted())")
                            .font(.system(size: 12, weight: .regular, design: .rounded))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    StatusBadge(text: report.titleID, color: theme.textMuted)
                }

                Text(report.summary)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.20)))

                if report.cheatSafeMode {
                    HStack(spacing: 8) {
                        Image(systemName: "wand.and.stars")
                        Text("Cheats were on. The next start is in safe mode until you restore them.")
                    }
                    .font(.system(size: 12, weight: .regular, design: .rounded))
                    .foregroundStyle(theme.danger)
                }

                HStack(spacing: 8) {
                    ForEach(0..<2, id: \.self) { button in
                        Button {
                            index = button
                            activate(button)
                        } label: {
                            Text(button == 0 ? (exporting ? "Exporting…" : "Export issue bundle") : "Dismiss")
                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .foregroundStyle(button == 0 ? theme.backgroundTop : theme.text)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(button == 0 ? theme.text : theme.surfaceRaised)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(button == 0 ? Color.clear : theme.border, lineWidth: 1))
                        .focusRing(index == button, theme: theme, radius: 8)
                        .disabled(exporting)
                        .onHover { inside in
                            if inside { index = button }
                        }
                    }
                }
                Text("Nothing is uploaded. The bundle is written to \(AppPaths.displayPath(AppPaths.diagnostics)).")
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(theme.textMuted)
            }
            .padding(24)
            .frame(width: 620, alignment: .leading)
            .consolePanel(theme, radius: 16)
            .padding(24)
        }
        .onAppear { controller.pushScreen("crash-report") }
        .onDisappear { controller.popScreen("crash-report") }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("crash-report") else { return }
            switch input {
            case .left, .right, .pageUp, .pageDown: index = index == 0 ? 1 : 0
            case .confirm: activate(index)
            case .back: diagnostics.dismiss()
            default: break
            }
        }
    }

    private func activate(_ button: Int) {
        if button == 1 {
            diagnostics.dismiss()
            return
        }
        guard !exporting else { return }
        exporting = true
        Task {
            do {
                let url = try await diagnostics.export(report)
                app.showToast("Issue bundle: \(url.lastPathComponent)", style: .success)
                app.reveal(url)
            } catch {
                app.showToast("Could not write the issue bundle: \(error.localizedDescription)", style: .error)
            }
            exporting = false
        }
    }
}
