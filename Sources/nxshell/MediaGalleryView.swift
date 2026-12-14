import AVKit
import NXShellCore
import SwiftUI

struct MediaGalleryView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var media: MediaLibrary

    @State private var selected = 0
    @State private var pointerSelection = false
    @State private var viewer: MediaItem?
    @State private var pendingDelete: MediaItem?

    private let columns = 4
    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Media")
                            .font(.system(size: 28, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.text)
                        Text("\(media.items.count) capture\(media.items.count == 1 ? "" : "s") · controller Capture saves here")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    Button {
                        media.reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .foregroundStyle(theme.text)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surfaceRaised))
                }

                if media.items.isEmpty {
                    EmptyStateView(
                        symbol: "camera.metering.center.weighted",
                        title: "No captures yet",
                        message: "Press the controller Capture button while you play: a short press saves a screenshot, a long press saves the last 30 seconds as a clip.",
                        theme: theme
                    )
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(minimum: 180), spacing: 16), count: columns),
                                spacing: 16
                            ) {
                                ForEach(Array(media.items.enumerated()), id: \.element.id) { index, item in
                                    mediaCard(item, index: index)
                                        .id(item.id)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .onChange(of: selected) { _, value in
                            guard !pointerSelection, media.items.indices.contains(value) else { return }
                            withAnimation(.easeOut(duration: 0.18)) {
                                proxy.scrollTo(media.items[value].id, anchor: .center)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            if let viewer {
                MediaViewer(item: viewer, onClose: { self.viewer = nil })
                    .zIndex(2)
            }

            if let pendingDelete {
                ControllerConfirmOverlay(
                    title: "Delete this capture?",
                    message: pendingDelete.name,
                    confirmLabel: "Delete",
                    danger: true,
                    onConfirm: {
                        try? media.delete(pendingDelete)
                        selected = min(selected, max(0, media.items.count - 1))
                        self.pendingDelete = nil
                    },
                    onCancel: { self.pendingDelete = nil }
                )
                .zIndex(3)
            }
        }
        .onAppear {
            controller.pushScreen(AppSection.media.screenID)
            media.reload()
        }
        .onDisappear { controller.popScreen(AppSection.media.screenID) }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen(AppSection.media.screenID) else { return }
            handle(input)
        }
        .onChange(of: media.items.count) { _, count in
            selected = count == 0 ? 0 : min(selected, count - 1)
        }
    }

    private func mediaCard(_ item: MediaItem, index: Int) -> some View {
        let focused = selected == index
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.04))
                if item.kind == .screenshot, let image = NSImage(contentsOf: item.url) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: item.kind == .clip ? "film.stack.fill" : "photo.fill")
                        .font(.system(size: 32, weight: .regular))
                        .foregroundStyle(theme.textMuted)
                }
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topTrailing) {
                StatusBadge(text: item.kind == .clip ? "Clip" : "PNG", color: item.kind == .clip ? theme.accent : theme.textMuted)
                    .padding(8)
            }
            Text(item.name)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(theme.text)
                .lineLimit(1)
            Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(theme.textMuted)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(focused ? theme.surfaceRaised : Color.white.opacity(0.018)))
        .focusRing(focused, theme: theme, radius: 12)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                pointerSelection = true
                selected = index
            }
        }
        .onTapGesture {
            pointerSelection = true
            selected = index
            viewer = item
        }
        .contextMenu {
            Button("Open") { viewer = item }
            Button("Show in Finder") { app.reveal(item.url) }
            Button("Delete", role: .destructive) { pendingDelete = item }
        }
    }

    private func handle(_ input: ConsoleInput) {
        guard !app.isGameRunning else { return }
        pointerSelection = false
        let count = media.items.count
        switch input {
        case .left:
            if count > 0 { selected = max(0, selected - 1) }
        case .right:
            if count > 0 { selected = min(count - 1, selected + 1) }
        case .up:
            if count > 0 { selected = max(0, selected - columns) }
        case .down:
            if count > 0 { selected = min(count - 1, selected + columns) }
        case .confirm:
            if media.items.indices.contains(selected) { viewer = media.items[selected] }
        case .secondary:
            if media.items.indices.contains(selected) { pendingDelete = media.items[selected] }
        case .tertiary:
            media.reload()
            app.showToast("Media refreshed.")
        default:
            break
        }
    }
}

private struct MediaViewer: View {
    let item: MediaItem
    let onClose: () -> Void

    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @State private var player: AVPlayer?
    @State private var playing = true

    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack {
            Color.black.opacity(0.88).ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 18, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.text)
                        Text(item.url.path)
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(theme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
                Group {
                    if item.kind == .screenshot, let image = NSImage(contentsOf: item.url) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else if let player {
                        VideoPlayer(player: player)
                    } else {
                        ContentUnavailableView("Cannot open this clip", systemImage: "film", description: Text(item.url.lastPathComponent))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                HStack(spacing: 8) {
                    if item.kind == .clip {
                        HintChip(glyph: controller.glyphs.confirm, label: playing ? "Pause" : "Play", theme: theme)
                        HintChip(glyph: "arrow.left.arrow.right", label: "Seek 10 s", theme: theme)
                    }
                    HintChip(glyph: controller.glyphs.back, label: "Close", theme: theme)
                }
            }
            .padding(24)
            .frame(maxWidth: 1100, maxHeight: 820)
            .consolePanel(theme, radius: 16)
            .padding(24)
        }
        .onAppear {
            controller.pushScreen("media-viewer")
            if item.kind == .clip {
                let player = AVPlayer(url: item.url)
                self.player = player
                player.play()
            }
        }
        .onDisappear {
            controller.popScreen("media-viewer")
            player?.pause()
            player = nil
        }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("media-viewer") else { return }
            switch input {
            case .back, .menu:
                onClose()
            case .confirm:
                guard let player else { return }
                if playing { player.pause() } else { player.play() }
                playing.toggle()
            case .left:
                player?.seek(to: CMTimeAdd(player?.currentTime() ?? .zero, CMTime(seconds: -10, preferredTimescale: 600)))
            case .right:
                player?.seek(to: CMTimeAdd(player?.currentTime() ?? .zero, CMTime(seconds: 10, preferredTimescale: 600)))
            default:
                break
            }
        }
    }
}
