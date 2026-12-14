import NXShellCore
import SwiftUI

enum DetailTab: String, CaseIterable, Identifiable, Equatable {
    case overview
    case settings
    case cheats
    case mods
    case players
    case saves
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .settings: "Settings"
        case .cheats: "Cheats"
        case .mods: "Mods"
        case .players: "Players"
        case .saves: "Saves"
        case .tools: "Tools"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "info.circle.fill"
        case .settings: "slider.horizontal.3"
        case .cheats: "wand.and.stars"
        case .mods: "puzzlepiece.extension.fill"
        case .players: "person.2.fill"
        case .saves: "externaldrive.fill.badge.timemachine"
        case .tools: "wrench.and.screwdriver.fill"
        }
    }
}

private enum DetailFocus: Equatable {
    case tabs
    case rows
}

private enum DetailAction: Equatable {
    case none
    case play
    case terminate
    case prewarm
    case resetSettings
    case goTab(DetailTab)
    case adjustSetting(String)
    case toggleCheat(build: String, name: String)
    case toggleCheatMaster
    case toggleMod(String)
    case activateProfile(String)
    case createProfile
    case deleteActiveProfile
    case backupSave
    case exportPrewarm
    case importPrewarm
    case updateNXNative
    case cleanCache
    case reveal(URL)
    case openSupport
    case openLog
}

private enum DetailKind: Equatable {
    case info
    case action
    case toggle
    case adjust
    case warning
    case destructive
}

private struct DetailItem: Identifiable, Equatable {
    let id: String
    var group: String?
    let title: String
    var subtitle: String?
    var value: String?
    var trailing: String?
    var symbol: String
    var action: DetailAction
    var kind: DetailKind = .action
}

private enum DetailConfirm: Identifiable {
    case resetSettings
    case deleteProfile
    case cleanCache

    var id: String {
        switch self {
        case .resetSettings: "reset"
        case .deleteProfile: "delete-profile"
        case .cleanCache: "clean-cache"
        }
    }

    var title: String {
        switch self {
        case .resetSettings: "Reset this game's settings?"
        case .deleteProfile: "Delete this player profile?"
        case .cleanCache: "Clean intermediate build cache?"
        }
    }

    var message: String {
        switch self {
        case .resetSettings: "Every saved choice goes back to the tested default from the game's launcher.json."
        case .deleteProfile: "The profile folder goes to the Trash. Its saves can be restored from there."
        case .cleanCache: "Extracted games, shader cache and temporary build files are deleted. The next build starts from the beginning."
        }
    }

    var confirmLabel: String {
        switch self {
        case .resetSettings: "Reset"
        case .deleteProfile: "Delete"
        case .cleanCache: "Clean"
        }
    }

    var danger: Bool {
        switch self {
        case .resetSettings, .cleanCache: false
        case .deleteProfile: true
        }
    }
}

struct GameDetailView: View {
    let game: Game
    let onClose: () -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var metadata: MetadataService
    @EnvironmentObject private var playtime: PlaytimeStore
    @EnvironmentObject private var gameConfig: GameConfigManager
    @EnvironmentObject private var builds: BuildManager

    @StateObject private var cheats: CheatStore
    @StateObject private var mods: ModStore
    @StateObject private var saves: SaveProfileStore

    @State private var tab: DetailTab = .overview
    @State private var focus: DetailFocus = .tabs
    @State private var rowIndex = 0
    @State private var pointerSelection = false
    @State private var confirm: DetailConfirm?

    private var theme: ConsoleTheme { settings.value.theme.console }

    init(game: Game, onClose: @escaping () -> Void) {
        self.game = game
        self.onClose = onClose
        _cheats = StateObject(wrappedValue: CheatStore(titleID: game.titleID))
        _mods = StateObject(wrappedValue: ModStore(titleID: game.titleID))
        _saves = StateObject(wrappedValue: SaveProfileStore(titleID: game.titleID))
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.74)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 0) {
                header
                tabBar
                Rectangle().fill(theme.border).frame(height: 1)
                rows
                footer
            }
            .frame(maxWidth: 1180, maxHeight: 780)
            .consolePanel(theme, radius: 16)
            .padding(24)

            if let confirm {
                ControllerConfirmOverlay(
                    title: confirm.title,
                    message: confirm.message,
                    confirmLabel: confirm.confirmLabel,
                    danger: confirm.danger,
                    onConfirm: {
                        perform(confirm)
                        self.confirm = nil
                    },
                    onCancel: { self.confirm = nil }
                )
                .zIndex(3)
            }
        }
        .onAppear {
            gameConfig.refresh([game])
            controller.pushScreen("game-detail")
        }
        .onDisappear { controller.popScreen("game-detail") }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("game-detail") else { return }
            handle(input)
        }
        .onChange(of: tab) { _, _ in
            rowIndex = 0
            focus = .tabs
        }
        .onChange(of: items.count) { _, count in
            if rowIndex >= count {
                rowIndex = max(0, count - 1)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            GameCover(game: game, metadata: metadata.metadata(for: game.titleID), size: 64, accent: theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(metadata.metadata(for: game.titleID)?.name ?? game.name)
                    .font(.system(size: 24, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.text)
                HStack(spacing: 8) {
                    StatusBadge(text: game.titleID, color: theme.textMuted)
                    StatusBadge(text: "Switch \(game.switchGeneration)", color: theme.accent)
                    if let fps = game.fpsTarget {
                        StatusBadge(text: "\(fps) FPS", color: theme.success)
                    }
                    if let record = playtime.record(for: game.id), record.seconds > 0 {
                        StatusBadge(text: playtime.formattedPlaytime(record.seconds), color: theme.textMuted, symbol: "clock.fill")
                    }
                }
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(theme.textMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(DetailTab.allCases) { item in
                Button {
                    tab = item
                    focus = .rows
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol).font(.system(size: 12, weight: .medium))
                        Text(item.title).font(.system(size: 12, weight: .medium, design: .rounded))
                    }
                    .foregroundStyle(tab == item ? theme.text : theme.textMuted)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tab == item ? theme.surfaceRaised : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tab == item && focus == .tabs ? theme.accent : .clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside {
                        focus = .tabs
                        tab = item
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if let group = item.group, index == 0 || items[index - 1].group != group {
                            SectionLabel(text: group, theme: theme)
                                .padding(.top, index == 0 ? 4 : 16)
                                .padding(.bottom, 4)
                        }
                        ActionRow(
                            symbol: item.symbol,
                            title: item.title,
                            subtitle: item.subtitle,
                            value: item.value,
                            trailing: item.trailing,
                            focused: focus == .rows && rowIndex == index,
                            theme: theme,
                            danger: item.kind == .warning || item.kind == .destructive
                        )
                        .id(item.id)
                        .onHover { inside in
                            if inside {
                                pointerSelection = true
                                focus = .rows
                                rowIndex = index
                            }
                        }
                        .onTapGesture {
                            pointerSelection = true
                            focus = .rows
                            rowIndex = index
                            activate(item, direction: 1)
                        }
                    }
                    if items.isEmpty {
                        Text("Nothing here yet")
                            .font(.system(size: 13, weight: .regular, design: .rounded))
                            .foregroundStyle(theme.textMuted)
                            .padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .onChange(of: rowIndex) { _, _ in
                guard !pointerSelection, focus == .rows, items.indices.contains(rowIndex) else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(items[rowIndex].id, anchor: .center)
                }
            }
            .onChange(of: focus) { _, newValue in
                guard !pointerSelection, newValue == .rows, items.indices.contains(rowIndex) else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(items[rowIndex].id, anchor: .center)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            HintChip(glyph: controller.glyphs.confirm, label: focus == .tabs ? "Open" : "Choose", theme: theme)
            HintChip(glyph: "arrow.left.arrow.right", label: focus == .tabs ? "Tab" : "Adjust", theme: theme)
            HintChip(glyph: controller.glyphs.back, label: "Close", theme: theme)
            Spacer()
            Text(game.appURL.path)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(theme.textMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(theme.border).frame(height: 1) }
    }

    private var items: [DetailItem] {
        switch tab {
        case .overview: overviewItems
        case .settings: settingItems
        case .cheats: cheatItems
        case .mods: modItems
        case .players: playerItems
        case .saves: saveItems
        case .tools: toolItems
        }
    }

    private var overviewItems: [DetailItem] {
        var result: [DetailItem] = []
        if let session = gameConfig.runningSession {
            if session.titleID == game.titleID {
                result.append(DetailItem(id: "play", group: "Actions", title: "Close running game", subtitle: "The game is running now", value: "Stop", symbol: "stop.fill", action: .terminate, kind: .destructive))
            } else {
                result.append(DetailItem(id: "play", group: "Actions", title: "Another game is running", subtitle: session.gameName, value: "Wait", symbol: "hourglass", action: .none, kind: .info))
            }
        } else {
            result.append(DetailItem(id: "play", group: "Actions", title: "Play", subtitle: "Start without the game's settings window", value: "A", symbol: "play.fill", action: .play))
        }
        result.append(DetailItem(id: "settings", group: "Actions", title: "Game settings", subtitle: "Flags from this game's launcher.json", symbol: "slider.horizontal.3", action: .goTab(.settings)))
        result.append(DetailItem(id: "cheats", group: "Actions", title: "Mods and cheats", subtitle: "Applied at the next start", symbol: "wand.and.stars", action: .goTab(.cheats)))
        result.append(DetailItem(id: "prewarm", group: "Actions", title: "Sync community shader cache", subtitle: "Runs nxnative --update-prewarm without opening the game", symbol: "arrow.triangle.2.circlepath", action: .prewarm))
        result.append(DetailItem(id: "info-title", group: "About", title: "Title ID", value: game.titleID, symbol: "number", action: .none, kind: .info))
        result.append(DetailItem(id: "info-bundle", group: "About", title: "Bundle", value: game.bundleID, symbol: "shippingbox.fill", action: .none, kind: .info))
        result.append(DetailItem(id: "info-version", group: "About", title: "Version", value: game.version.isEmpty ? "Unknown" : game.version, symbol: "tag.fill", action: .none, kind: .info))
        result.append(DetailItem(id: "info-platform", group: "About", title: "Console", value: "Switch \(game.switchGeneration)", symbol: "gamecontroller.fill", action: .none, kind: .info))
        if let commit = game.commit {
            result.append(DetailItem(id: "info-commit", group: "About", title: "nxnative commit", value: String(commit.prefix(12)), symbol: "chevron.left.forwardslash.chevron.right", action: .none, kind: .info))
        }
        if let chain = game.chain {
            result.append(DetailItem(id: "info-chain", group: "About", title: "Shader chain", value: chain, symbol: "link", action: .none, kind: .info))
        }
        if let buildID = game.buildID {
            result.append(DetailItem(id: "info-build", group: "About", title: "Main build ID", value: String(buildID.prefix(16)), symbol: "hammer.fill", action: .none, kind: .info))
        }
        result.append(DetailItem(id: "info-path", group: "About", title: "App folder", value: AppPaths.displayPath(game.appURL), symbol: "folder.fill", action: .reveal(game.appURL), kind: .action))
        return result
    }

    private var settingItems: [DetailItem] {
        guard let configuration = gameConfig.cachedConfiguration(for: game), let launcher = configuration.launcher else {
            return [DetailItem(id: "no-settings", group: "Settings", title: "No settings list", subtitle: "This app has no launcher.json, so it starts as it is.", symbol: "info.circle", action: .none, kind: .info)]
        }
        var result: [DetailItem] = []
        for section in launcher.sections {
            for row in configuration.rows(in: section) {
                result.append(
                    DetailItem(
                        id: "setting-\(row.setting.env)",
                        group: section,
                        title: row.setting.label,
                        subtitle: row.setting.note.isEmpty ? row.source.label : "\(row.setting.note) · \(row.source.label)",
                        value: row.setting.title(for: row.value),
                        symbol: symbol(for: row.setting),
                        action: row.isFixed ? .none : .adjustSetting(row.setting.env),
                        kind: row.isFixed ? .info : .adjust
                    )
                )
            }
        }
        result.append(DetailItem(id: "reset-settings", group: "Settings", title: "Reset to tested defaults", subtitle: "Clears every saved choice", symbol: "arrow.counterclockwise", action: .resetSettings, kind: .destructive))
        return result
    }

    private var cheatItems: [DetailItem] {
        var result: [DetailItem] = []
        if cheats.safeModeWarning {
            result.append(
                DetailItem(
                    id: "cheat-safe-mode",
                    group: "Attention",
                    title: "Cheat safe mode",
                    subtitle: "The last run with cheats did not exit cleanly. The game starts with every cheat off until you restore them.",
                    value: "Check",
                    symbol: "exclamationmark.triangle.fill",
                    action: .none,
                    kind: .warning
                )
            )
        }
        result.append(
            DetailItem(
                id: "cheat-master",
                group: "Cheats",
                title: "Master switch",
                subtitle: cheats.masterDisabled ? "All cheats are blocked" : "Cheats may run when the game starts",
                value: cheats.masterDisabled ? "Blocked" : "Allowed",
                symbol: "power",
                action: .toggleCheatMaster,
                kind: .toggle
            )
        )
        if cheats.builds.isEmpty {
            result.append(DetailItem(id: "no-cheats", group: "Cheats", title: "No cheat files", subtitle: "Put Atmosphère cheat files in \(AppPaths.displayPath(cheats.root)).", symbol: "tray", action: .none, kind: .info))
        }
        for build in cheats.builds {
            for entry in build.entries {
                let actionable = !entry.isMaster && !entry.isOnePass
                result.append(
                    DetailItem(
                        id: "cheat-\(build.buildID)-\(entry.name)",
                        group: "Build \(build.buildID)",
                        title: entry.name,
                        subtitle: entry.note ?? entry.section,
                        value: entry.isMaster ? "Always on" : entry.isOnePass ? "One-shot" : (entry.enabled ? "On" : "Off"),
                        symbol: entry.isMaster ? "crown.fill" : "wand.and.stars",
                        action: actionable ? .toggleCheat(build: build.buildID, name: entry.name) : .none,
                        kind: actionable ? .toggle : .info
                    )
                )
            }
        }
        return result
    }

    private var modItems: [DetailItem] {
        var result: [DetailItem] = []
        if mods.mods.isEmpty {
            result.append(DetailItem(id: "no-mods", group: "Mods", title: "No mods installed", subtitle: "Put mod folders with a romfs or exefs folder in \(AppPaths.displayPath(mods.modsDirectory)).", symbol: "puzzlepiece", action: .none, kind: .info))
        }
        for mod in mods.mods {
            result.append(
                DetailItem(
                    id: "mod-\(mod.folder)",
                    group: "Mods",
                    title: mod.name,
                    subtitle: mod.hasExefs && !mod.hasRomfs ? "ExeFS-only: prepare it with prepare_mod.py first" : mod.folder,
                    value: mod.canEnable ? (mod.enabled ? "On" : "Off") : "Unavailable",
                    symbol: "puzzlepiece.extension.fill",
                    action: mod.canEnable ? .toggleMod(mod.folder) : .none,
                    kind: mod.canEnable ? .toggle : .info
                )
            )
        }
        return result
    }

    private var playerItems: [DetailItem] {
        var result: [DetailItem] = []
        for profile in saves.profiles {
            result.append(
                DetailItem(
                    id: "profile-\(profile.id)",
                    group: "Profiles",
                    title: profile.name,
                    subtitle: profile.isDefault ? "The game's usual save folder" : AppPaths.displayPath(saves.saveURL(for: profile)),
                    value: saves.activeID == profile.id ? "Active" : "Use",
                    symbol: profile.isDefault ? "person.crop.circle.fill" : "person.crop.circle",
                    action: .activateProfile(profile.id),
                    kind: .action
                )
            )
        }
        result.append(DetailItem(id: "profile-create", group: "Profiles", title: "Create profile from current save", subtitle: "Adds Player \(saves.profiles.count + 1)", symbol: "plus.circle.fill", action: .createProfile))
        if !saves.activeProfile.isDefault {
            result.append(DetailItem(id: "profile-delete", group: "Profiles", title: "Delete active profile", subtitle: saves.activeProfile.name, symbol: "trash.fill", action: .deleteActiveProfile, kind: .destructive))
        }
        return result
    }

    private var saveItems: [DetailItem] {
        var result: [DetailItem] = [
            DetailItem(id: "save-backup", group: "Snapshots", title: "Back up save now", subtitle: "Keeps the last five snapshots", symbol: "externaldrive.fill.badge.plus", action: .backupSave)
        ]
        if saves.snapshots.isEmpty {
            result.append(DetailItem(id: "save-empty", group: "Snapshots", title: "No snapshots yet", subtitle: "A snapshot is also made before a start with mods or cheats on.", symbol: "clock.arrow.circlepath", action: .none, kind: .info))
        }
        for snapshot in saves.snapshots {
            result.append(
                DetailItem(
                    id: "snapshot-\(snapshot.id)",
                    group: "Snapshots",
                    title: snapshot.name,
                    subtitle: "\(snapshot.date.formatted()) · \(snapshot.reason)",
                    value: ByteCountFormatter.string(fromByteCount: snapshot.bytes, countStyle: .file),
                    symbol: "doc.zipper",
                    action: .reveal(snapshot.url),
                    kind: .action
                )
            )
        }
        result.append(DetailItem(id: "save-folder", group: "Snapshots", title: "Open snapshots folder", subtitle: AppPaths.displayPath(AppPaths.snapshots), symbol: "folder.fill", action: .reveal(AppPaths.snapshots)))
        return result
    }

    private var toolItems: [DetailItem] {
        [
            DetailItem(id: "tool-prewarm", group: "Prewarm", title: "Sync community shader cache", subtitle: "Runs the game's --update-prewarm command", symbol: "arrow.triangle.2.circlepath", action: .prewarm),
            DetailItem(id: "tool-export-prewarm", group: "Prewarm", title: "Export prewarm list", subtitle: "Writes ~/Games/Prewarm/pso_user.tsv", symbol: "square.and.arrow.up", action: .exportPrewarm),
            DetailItem(id: "tool-import-prewarm", group: "Prewarm", title: "Import prewarm list", subtitle: "Reads ~/Games/Prewarm/pso_user.tsv", symbol: "square.and.arrow.down", action: .importPrewarm),
            DetailItem(id: "tool-update", group: "nxnative", title: "Update nxnative", subtitle: "git pull --ff-only in \(AppPaths.displayPath(settings.value.nxnativeURL))", symbol: "arrow.down.circle.fill", action: .updateNXNative),
            DetailItem(id: "tool-clean", group: "nxnative", title: "Clean intermediate build cache", subtitle: AppPaths.displayPath(AppPaths.work), symbol: "trash.slash.fill", action: .cleanCache, kind: .destructive),
            DetailItem(id: "tool-support", group: "Files", title: "Open game support folder", subtitle: AppPaths.displayPath(game.supportURL), symbol: "folder.fill", action: .openSupport),
            DetailItem(id: "tool-log", group: "Files", title: "Open game log", subtitle: "~/Library/Logs/nxnative/\(game.titleID).log", symbol: "doc.text.magnifyingglass", action: .openLog),
            DetailItem(id: "tool-app", group: "Files", title: "Show app in Finder", subtitle: AppPaths.displayPath(game.appURL), symbol: "magnifyingglass", action: .reveal(game.appURL)),
        ]
    }

    private func symbol(for setting: LauncherSetting) -> String {
        switch setting.kind {
        case .choice: "list.bullet.circle.fill"
        case .range: "dial.medium.fill"
        case .toggle: "switch.2"
        }
    }

    private func handle(_ input: ConsoleInput) {
        pointerSelection = false
        let items = self.items
        switch focus {
        case .tabs:
            switch input {
            case .left, .pageUp:
                cycleTab(-1)
            case .right, .pageDown:
                cycleTab(1)
            case .down, .confirm:
                if !items.isEmpty { focus = .rows }
            case .back, .menu:
                onClose()
            default:
                break
            }
        case .rows:
            switch input {
            case .up:
                if rowIndex == 0 {
                    focus = .tabs
                } else {
                    rowIndex -= 1
                }
            case .down:
                if rowIndex < items.count - 1 { rowIndex += 1 }
            case .left:
                if items.indices.contains(rowIndex) { activate(items[rowIndex], direction: -1) }
            case .right, .confirm:
                if items.indices.contains(rowIndex) { activate(items[rowIndex], direction: 1) }
            case .pageUp:
                cycleTab(-1)
            case .pageDown:
                cycleTab(1)
            case .back, .menu:
                onClose()
            default:
                break
            }
        }
    }

    private func cycleTab(_ delta: Int) {
        let all = DetailTab.allCases
        guard let index = all.firstIndex(of: tab) else { return }
        tab = all[(index + delta + all.count) % all.count]
        rowIndex = 0
    }

    private func activate(_ item: DetailItem, direction: Int) {
        switch item.action {
        case .none:
            break
        case .play:
            app.launch(game)
            onClose()
        case .terminate:
            app.terminateGame()
        case .prewarm:
            Task {
                let result = await gameConfig.prewarm(game)
                app.showToast("\(result.outcome.title): \(result.message)", style: result.outcome == .updated || result.outcome == .up_to_date ? .success : .error)
            }
        case .resetSettings:
            confirm = .resetSettings
        case .goTab(let next):
            tab = next
            focus = .rows
            rowIndex = 0
        case .adjustSetting(let env):
            guard let configuration = gameConfig.cachedConfiguration(for: game),
                let row = configuration.rows.first(where: { $0.setting.env == env }),
                !row.isFixed
            else { return }
            let next = row.setting.nextValue(after: row.value, direction: direction)
            gameConfig.setSetting(game, env: env, value: next)
        case .toggleCheat(let build, let name):
            cheats.toggle(buildID: build, entryName: name)
        case .toggleCheatMaster:
            cheats.setMasterDisabled(!cheats.masterDisabled)
        case .toggleMod(let folder):
            mods.toggle(folder)
        case .activateProfile(let id):
            saves.activate(id)
            app.showToast("Player: \(saves.activeProfile.name)")
        case .createProfile:
            do {
                let name = "Player \(saves.profiles.count + 1)"
                try saves.create(name: name, copyCurrent: true)
                if let created = saves.profiles.last {
                    saves.activate(created.id)
                }
                app.showToast("Created \(name).", style: .success)
            } catch {
                app.showToast("Could not create the profile: \(error.localizedDescription)", style: .error)
            }
        case .deleteActiveProfile:
            confirm = .deleteProfile
        case .backupSave:
            Task {
                do {
                    if let url = try await saves.snapshotSave(reason: "Manual") {
                        saves.reloadSnapshots()
                        app.showToast("Saved \(url.lastPathComponent).", style: .success)
                    } else {
                        app.showToast("There is no save to back up yet.", style: .error)
                    }
                } catch {
                    app.showToast("Could not back up the save: \(error.localizedDescription)", style: .error)
                }
            }
        case .exportPrewarm:
            exportPrewarm()
        case .importPrewarm:
            importPrewarm()
        case .updateNXNative:
            Task {
                let result = await builds.updateNXNative()
                switch result {
                case .success(let update):
                    app.showToast(update.changed ? "nxnative: \(update.shortOld) → \(update.shortNew)" : "nxnative is already up to date.", style: .success)
                case .failure(let error):
                    app.showToast(error.localizedDescription, style: .error)
                }
            }
        case .cleanCache:
            confirm = .cleanCache
        case .reveal(let url):
            app.reveal(url)
        case .openSupport:
            try? FileManager.default.createDirectory(at: game.supportURL, withIntermediateDirectories: true)
            app.reveal(game.supportURL)
        case .openLog:
            let log = AppPaths.home.appendingPathComponent("Library/Logs/nxnative/\(game.titleID).log")
            if FileManager.default.fileExists(atPath: log.path) {
                app.reveal(log)
            } else {
                app.showToast("No log for this game yet.", style: .error)
            }
        }
    }

    private func perform(_ confirm: DetailConfirm) {
        switch confirm {
        case .resetSettings:
            gameConfig.resetSettings(game)
            app.showToast("Settings reset to tested defaults.", style: .success)
        case .deleteProfile:
            do {
                try saves.delete(saves.activeID)
                app.showToast("Profile moved to the Trash.", style: .success)
            } catch {
                app.showToast("Could not delete the profile: \(error.localizedDescription)", style: .error)
            }
        case .cleanCache:
            do {
                let freed = try builds.cleanCache()
                app.showToast("Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)).", style: .success)
            } catch {
                app.showToast(error.localizedDescription, style: .error)
            }
        }
    }

    private func prewarmFolder() -> URL {
        AppPaths.home.appendingPathComponent("Games/Prewarm", isDirectory: true)
    }

    private func exportPrewarm() {
        let folder = prewarmFolder()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent("pso_user.tsv")
            try gameConfig.exportPrewarm(game, to: target)
            app.showToast("Exported to \(AppPaths.displayPath(target)).", style: .success)
        } catch {
            app.showToast("Could not export the prewarm list: \(error.localizedDescription)", style: .error)
        }
    }

    private func importPrewarm() {
        let source = prewarmFolder().appendingPathComponent("pso_user.tsv")
        guard FileManager.default.fileExists(atPath: source.path) else {
            app.showToast("Put pso_user.tsv in \(AppPaths.displayPath(source.deletingLastPathComponent())).", style: .error)
            return
        }
        do {
            try gameConfig.importPrewarm(game, from: source)
            app.showToast("Imported the prewarm list.", style: .success)
        } catch {
            app.showToast("Could not import the prewarm list: \(error.localizedDescription)", style: .error)
        }
    }
}
