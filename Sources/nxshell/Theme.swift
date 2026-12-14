import NXShellCore
import SwiftUI

struct ConsoleTheme {
    let accent: Color
    let backgroundTop: Color
    let backgroundBottom: Color
    let surface: Color
    let surfaceRaised: Color
    let panel: Color
    let panelRaised: Color
    let text: Color
    let textSecondary: Color
    let textMuted: Color
    let border: Color
    let danger: Color
    let success: Color

    var controlRadius: CGFloat { 8 }
    var cardRadius: CGFloat { 14 }
    var panelRadius: CGFloat { 16 }
}

extension ShellTheme {
    var console: ConsoleTheme {
        let accent: Color
        switch self {
        case .midnight: accent = Color(red: 0.45, green: 0.80, blue: 0.92)
        case .slate: accent = Color(red: 0.66, green: 0.70, blue: 0.76)
        case .crimson: accent = Color(red: 0.88, green: 0.36, blue: 0.38)
        case .ocean: accent = Color(red: 0.28, green: 0.62, blue: 0.86)
        case .forest: accent = Color(red: 0.34, green: 0.72, blue: 0.52)
        case .ember: accent = Color(red: 0.86, green: 0.56, blue: 0.30)
        case .amethyst: accent = Color(red: 0.64, green: 0.48, blue: 0.78)
        case .rose: accent = Color(red: 0.84, green: 0.42, blue: 0.58)
        }
        return ConsoleTheme(
            accent: accent,
            backgroundTop: Color(red: 0.055, green: 0.059, blue: 0.067),
            backgroundBottom: Color(red: 0.031, green: 0.035, blue: 0.043),
            surface: Color(red: 0.086, green: 0.090, blue: 0.102),
            surfaceRaised: Color(red: 0.122, green: 0.129, blue: 0.145),
            panel: Color(red: 0.094, green: 0.098, blue: 0.110),
            panelRaised: Color(red: 0.137, green: 0.145, blue: 0.161),
            text: Color(red: 0.945, green: 0.945, blue: 0.949),
            textSecondary: Color(red: 0.706, green: 0.714, blue: 0.733),
            textMuted: Color(red: 0.522, green: 0.529, blue: 0.553),
            border: Color.white.opacity(0.08),
            danger: Color(red: 0.898, green: 0.282, blue: 0.302),
            success: Color(red: 0.298, green: 0.765, blue: 0.541)
        )
    }
}

extension View {
    func consolePanel(_ theme: ConsoleTheme, radius: CGFloat = 16) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(theme.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(theme.border, lineWidth: 1)
                )
        )
    }

    func focusRing(_ focused: Bool, theme: ConsoleTheme, radius: CGFloat = 10) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(focused ? theme.accent : Color.clear, lineWidth: focused ? 1.5 : 0)
        )
        .animation(.easeOut(duration: 0.14), value: focused)
    }
}
