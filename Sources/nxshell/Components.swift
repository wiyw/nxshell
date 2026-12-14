import AppKit
import NXShellCore
import SwiftUI

struct NXMark: View {
    var size: CGFloat = 24
    var accent: Color

    var body: some View {
        Canvas { context, canvasSize in
            let width = canvasSize.width
            let height = canvasSize.height
            let strokeWidth = max(1.6, width * 0.094)

            var chevron = Path()
            chevron.move(to: CGPoint(x: width * 0.201, y: height * 0.293))
            chevron.addLine(to: CGPoint(x: width * 0.416, y: height * 0.50))
            chevron.addLine(to: CGPoint(x: width * 0.201, y: height * 0.707))
            context.stroke(
                chevron,
                with: .color(Color.white.opacity(0.92)),
                style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
            )

            let barHeight = height * 0.070
            let barY = height * 0.664
            let left = CGRect(x: width * 0.504, y: barY, width: width * 0.146, height: barHeight)
            let right = CGRect(x: width * 0.689, y: barY, width: width * 0.157, height: barHeight)
            context.fill(Path(roundedRect: left, cornerRadius: barHeight / 2), with: .color(Color.white.opacity(0.92)))
            context.fill(Path(roundedRect: right, cornerRadius: barHeight / 2), with: .color(accent))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ConsoleButton: View {
    let title: String
    let symbol: String
    var primary = false
    var theme: ConsoleTheme
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                Text(title)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
            }
            .foregroundStyle(primary ? theme.backgroundTop : theme.text)
            .padding(.horizontal, 20)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: theme.controlRadius, style: .continuous)
                    .fill(primary ? (hovering ? Color.white : theme.text) : (hovering ? theme.panelRaised : theme.surfaceRaised))
            )
            .overlay(
                RoundedRectangle(cornerRadius: theme.controlRadius, style: .continuous)
                    .strokeBorder(primary ? Color.clear : theme.border, lineWidth: 1)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

struct HintChip: View {
    let glyph: String
    let label: String
    var theme: ConsoleTheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: glyph)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.text)
                .frame(width: 20, height: 20)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.06)))
            Text(label)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundStyle(theme.textMuted)
        }
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 10, weight: .medium))
            }
            Text(text)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
        }
        .foregroundStyle(color.opacity(0.88))
    }
}

struct SectionLabel: View {
    let text: String
    var theme: ConsoleTheme

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(theme.textMuted)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var theme: ConsoleTheme

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(theme.textMuted)
            Text(title)
                .font(.system(size: 20, weight: .medium, design: .rounded))
                .foregroundStyle(theme.text)
            Text(message)
                .font(.system(size: 14, weight: .regular, design: .rounded))
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct GameCover: View {
    let game: Game
    let metadata: GameMetadata?
    var size: CGFloat
    var accent: Color = Color.white.opacity(0.8)

    private var radius: CGFloat { max(10, size * 0.16) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.05))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var fallback: some View {
        VStack(spacing: max(2, size * 0.025)) {
            Text(initials)
                .font(.system(size: size * 0.28, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.9))
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(accent)
                .frame(width: size * 0.24, height: max(2, size * 0.018))
            if size >= 96 {
                Text(game.titleID)
                    .font(.system(size: max(7, size * 0.042), weight: .regular, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.34))
            }
        }
    }

    private var initials: String {
        let ignored: Set<String> = ["the", "of", "and", "a", "an"]
        let words = game.name.split(separator: " ").map(String.init).filter { !ignored.contains($0.lowercased()) }
        let letters = words.prefix(2).compactMap(\.first)
        if letters.isEmpty, let first = game.name.first { return String(first).uppercased() }
        return letters.map { String($0).uppercased() }.joined()
    }

    private var image: NSImage? {
        if let url = metadata.flatMap({ MetadataArtworkLookup.cover($0, titleID: game.titleID) }),
            let image = NSImage(contentsOf: url)
        {
            return image
        }
        guard bundleHasIcon else { return nil }
        return NSWorkspace.shared.icon(forFile: game.appURL.path)
    }

    private static var iconExistence: [String: Bool] = [:]

    private var bundleHasIcon: Bool {
        let key = "\(game.appURL.path)-\(game.installedAt.timeIntervalSince1970)"
        if let cached = Self.iconExistence[key] { return cached }
        let result = readBundleHasIcon()
        Self.iconExistence[key] = result
        return result
    }

    private func readBundleHasIcon() -> Bool {
        guard let data = try? Data(contentsOf: game.infoPlistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return false }
        if let name = plist["CFBundleIconFile"] as? String, !name.isEmpty {
            let file = name.hasSuffix(".icns") ? name : name + ".icns"
            return FileManager.default.fileExists(atPath: game.appURL.appendingPathComponent("Contents/Resources/\(file)").path)
        }
        return plist["CFBundleIconName"] != nil || plist["CFBundleIcons"] != nil
    }
}

enum MetadataArtworkLookup {
    static func cover(_ metadata: GameMetadata, titleID: String) -> URL? {
        let folder = AppPaths.metadata.appendingPathComponent(titleID.uppercased(), isDirectory: true)
        for name in ["cover.png", "cover.jpg", "cover.jpeg", "cover-download.img"] {
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    static func banner(_ metadata: GameMetadata, titleID: String) -> URL? {
        let folder = AppPaths.metadata.appendingPathComponent(titleID.uppercased(), isDirectory: true)
        for name in ["banner.png", "banner.jpg", "banner.jpeg", "banner-download.img"] {
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }
}

struct BannerBackdrop: View {
    let titleID: String?
    var theme: ConsoleTheme

    var body: some View {
        ZStack {
            LinearGradient(colors: [theme.backgroundTop, theme.backgroundBottom], startPoint: .top, endPoint: .bottom)
            if let titleID, let image = artwork(titleID) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 48)
                    .opacity(0.26)
                    .clipped()
            }
            Color.black.opacity(0.18)
            LinearGradient(
                colors: [.clear, theme.backgroundBottom.opacity(0.82), theme.backgroundBottom],
                startPoint: .center,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    private func artwork(_ titleID: String) -> NSImage? {
        let folder = AppPaths.metadata.appendingPathComponent(titleID.uppercased(), isDirectory: true)
        for name in ["banner.png", "banner.jpg", "banner.jpeg", "banner-download.img", "cover.png", "cover.jpg", "cover.jpeg", "cover-download.img"] {
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                return NSImage(contentsOf: url)
            }
        }
        return nil
    }
}

struct ProgressBar: View {
    let fraction: Double
    var color: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                    .fill(color)
                    .frame(width: max(0, min(1, fraction)) * proxy.size.width)
            }
        }
        .frame(height: height)
    }
}

struct ToastView: View {
    let toast: ToastMessage
    var theme: ConsoleTheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(color)
            Text(toast.text)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(theme.text)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.panelRaised)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var symbol: String {
        switch toast.style {
        case .info: "info.circle"
        case .success: "checkmark.circle"
        case .error: "exclamationmark.triangle"
        }
    }

    private var color: Color {
        switch toast.style {
        case .info: theme.textSecondary
        case .success: theme.success
        case .error: theme.danger
        }
    }
}

struct ActionRow: View {
    let symbol: String
    let title: String
    var subtitle: String?
    var value: String?
    var trailing: String?
    let focused: Bool
    var theme: ConsoleTheme
    var danger = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(danger ? theme.danger : focused ? theme.accent : theme.textMuted)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(danger ? theme.danger : theme.text)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if let value {
                Text(value)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(focused ? theme.textSecondary : theme.textMuted)
                    .lineLimit(1)
            }
            if let trailing {
                Text(trailing)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(focused ? theme.surfaceRaised : Color.white.opacity(0.018))
        )
        .focusRing(focused, theme: theme, radius: 10)
    }
}

struct ControllerPadPill: View {
    let pad: PadInfo
    var theme: ConsoleTheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: pad.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.textMuted)
            Text("P\(pad.playerNumber)")
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundStyle(theme.textSecondary)
            if let battery = pad.batteryText {
                Text(battery)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle((pad.batteryPercent ?? 100) <= 20 && !pad.charging ? theme.danger : theme.textMuted)
            }
        }
    }
}

struct ControllerConfirmOverlay: View {
    let title: String
    let message: String
    let confirmLabel: String
    var danger = false
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @State private var index = 0

    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack {
            Color.black.opacity(0.70).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.text)
                Text(message)
                    .font(.system(size: 13, weight: .regular, design: .rounded))
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    confirmButton(index == 0)
                    confirmButton(index == 1)
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(width: 480, alignment: .leading)
            .consolePanel(theme, radius: 16)
        }
        .onAppear { controller.pushScreen("confirm-overlay") }
        .onDisappear { controller.popScreen("confirm-overlay") }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("confirm-overlay") else { return }
            switch input {
            case .left, .right, .pageUp, .pageDown: index = index == 0 ? 1 : 0
            case .confirm:
                if index == 0 { onConfirm() } else { onCancel() }
            case .back:
                onCancel()
            default:
                break
            }
        }
    }

    private func confirmButton(_ focused: Bool) -> some View {
        let first = index == 0
        return Button {
            if first { onConfirm() } else { onCancel() }
        } label: {
            Text(first ? confirmLabel : "Cancel")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity)
                .frame(height: 40)
        }
        .buttonStyle(PressableButtonStyle())
        .foregroundStyle(first ? (danger ? Color.white : theme.backgroundTop) : theme.text)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(first ? (danger ? theme.danger : theme.text) : theme.surfaceRaised)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(first ? Color.clear : theme.border, lineWidth: 1)
        )
        .focusRing(focused, theme: theme, radius: 8)
        .onHover { inside in
            if inside { index = first ? 0 : 1 }
        }
    }
}
