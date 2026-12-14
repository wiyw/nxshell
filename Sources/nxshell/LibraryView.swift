import NXShellCore
import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var metadata: MetadataService
    @EnvironmentObject private var playtime: PlaytimeStore

    @State private var detailGame: Game?

    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                if app.sortedGames.isEmpty {
                    emptyState
                } else {
                    selector(width: geometry.size.width, height: geometry.size.height)
                }
            }

            if let detailGame {
                GameDetailView(game: detailGame, onClose: { self.detailGame = nil })
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .onAppear { controller.pushScreen(AppSection.library.screenID) }
        .onDisappear { controller.popScreen(AppSection.library.screenID) }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen(AppSection.library.screenID) else { return }
            handle(input)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(theme.textMuted)
            Text("No games")
                .font(.system(size: 20, weight: .medium, design: .rounded))
                .foregroundStyle(theme.text)
            Text("Put nxnative Mac apps in \(settings.value.libraryDirectory), or build a NUP. Press A to open Builds.")
                .font(.system(size: 14, weight: .regular, design: .rounded))
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 380)
            ConsoleButton(title: "Open builds", symbol: "hammer", theme: theme) {
                app.section = .builds
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func selector(width: CGFloat, height: CGFloat) -> some View {
        let rawTile = min(max(height * 0.26, 152), 248)
        let tile = (rawTile / 4).rounded() * 4
        return VStack(spacing: 12) {
            Spacer(minLength: 24)
            selectedCaption
            gameRail(tile: tile, width: width)
            Spacer(minLength: 24)
        }
    }

    @ViewBuilder
    private var selectedCaption: some View {
        if let game = app.selectedGame {
            let meta = metadata.metadata(for: game.titleID)
            let record = playtime.record(for: game.id)
            VStack(spacing: 4) {
                Text(meta?.name ?? game.name)
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(captionMeta(game: game, meta: meta, record: record))
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
            .frame(height: 40)
        }
    }

    private func captionMeta(game: Game, meta: GameMetadata?, record: PlaytimeRecord?) -> String {
        var items: [String] = []
        if let publisher = meta?.publisher, !publisher.isEmpty {
            items.append(publisher)
        }
        if let record, record.seconds > 0 {
            items.append(playtime.formattedPlaytime(record.seconds))
        }
        items.append("Switch \(game.switchGeneration)")
        if let fps = game.fpsTarget {
            items.append("\(fps) fps")
        }
        return items.joined(separator: " · ")
    }

    private func gameRail(tile: CGFloat, width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    ForEach(Array(app.sortedGames.enumerated()), id: \.element.id) { index, game in
                        gameTile(game, index: index, tile: tile)
                            .id(game.id)
                    }
                }
                .padding(.horizontal, max(24, (width - tile) / 2))
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .onChange(of: app.libraryIndex) { _, value in
                guard app.sortedGames.indices.contains(value) else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(app.sortedGames[value].id, anchor: .center)
                }
            }
            .onAppear {
                if let id = app.selectedGame?.id {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    private func gameTile(_ game: Game, index: Int, tile: CGFloat) -> some View {
        let focused = app.libraryIndex == index
        let meta = metadata.metadata(for: game.titleID)
        let radius = max(10, tile * 0.16)
        return GameCover(game: game, metadata: meta, size: tile, accent: theme.accent)
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(focused ? theme.accent : Color.clear, lineWidth: focused ? 2 : 0)
            )
            .scaleEffect(focused ? 1.04 : 1)
            .zIndex(focused ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: focused)
            .contentShape(Rectangle())
            .onTapGesture {
                app.libraryIndex = index
            }
            .onTapGesture(count: 2) {
                app.libraryIndex = index
                app.launch(game)
            }
            .contextMenu {
                Button("Play") { app.launch(game) }
                Button("Game Details") {
                    app.libraryIndex = index
                    detailGame = game
                }
                Button("Show in Finder") { app.reveal(game.appURL) }
            }
    }

    private func handle(_ input: ConsoleInput) {
        guard detailGame == nil, !app.isGameRunning else { return }
        switch input {
        case .left, .up: move(-1)
        case .right, .down: move(1)
        case .confirm:
            if app.sortedGames.isEmpty {
                app.section = .builds
            } else {
                app.launchSelected()
            }
        case .secondary:
            if let game = app.selectedGame { detailGame = game }
        case .tertiary:
            app.librarySort = app.librarySort.next
            app.libraryIndex = 0
            app.showToast("Sort: \(app.librarySort.title)")
        case .menu, .back:
            app.section = .settings
        default:
            break
        }
    }

    private func move(_ delta: Int) {
        let count = app.sortedGames.count
        guard count > 0 else { return }
        app.libraryIndex = min(max(app.libraryIndex + delta, 0), count - 1)
    }
}
