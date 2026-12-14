import NXShellCore
import SwiftUI

private enum SettingsToggle: String {
    case fullscreen
    case sounds
    case haptics
    case keepAwake
    case onlineMetadata
    case capture
    case externalFullscreen
    case lockRefresh
    case watchFolder
    case autoPrepare
    case faceSwap
    case launchAtLogin
}

private enum FolderTarget: String {
    case library
    case nxnative
    case nup

    var title: String {
        switch self {
        case .library: "Game library folder"
        case .nxnative: "nxnative checkout"
        case .nup: "NUP watch folder"
        }
    }
}

private enum SettingsAction: Equatable {
    case toggle(SettingsToggle)
    case cycleTheme
    case chooseFolder(FolderTarget)
    case chooseAudio
    case chooseDisplayMode
    case movePad(String)
    case rescanLibrary
    case prepareEnvironment
    case rebuildSuggested
    case cleanCache
    case openSupport
    case openLogs
    case openLoginItems
    case openLicense
}

private enum SettingsKind {
    case toggle
    case adjust
    case action
    case choice
    case info
    case destructive
}

private struct SettingsItem: Identifiable, Equatable {
    let id: String
    var group: String?
    let title: String
    var subtitle: String?
    var value: String?
    let symbol: String
    let action: SettingsAction
    var kind: SettingsKind = .action
}

private enum SettingsChooser: Identifiable {
    case folder(FolderTarget)
    case audio
    case displayMode

    var id: String {
        switch self {
        case .folder(let target): "folder-\(target.rawValue)"
        case .audio: "audio"
        case .displayMode: "display"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var audio: AudioManager
    @EnvironmentObject private var display: DisplayManager
    @EnvironmentObject private var system: SystemManager
    @EnvironmentObject private var builds: BuildManager

    @State private var selected = 0
    @State private var pointerSelection = false
    @State private var chooser: SettingsChooser?
    @State private var confirmClean = false

    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Settings")
                            .font(.system(size: 28, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.text)
                        Text("Every row works with the controller: ◀ ▶ changes, A chooses.")
                            .font(.system(size: 12, weight: .regular, design: .rounded))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    StatusBadge(text: settings.value.theme.displayName, color: theme.accent, symbol: "paintpalette.fill")
                }

                ScrollViewReader { proxy in
                    ScrollView {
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
                                    focused: selected == index,
                                    theme: theme,
                                    danger: item.kind == .destructive
                                )
                                .id(item.id)
                                .onHover { inside in
                                    if inside {
                                        pointerSelection = true
                                        selected = index
                                    }
                                }
                                .onTapGesture {
                                    pointerSelection = true
                                    selected = index
                                    activate(item, direction: 1)
                                }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: selected) { _, value in
                        guard !pointerSelection, items.indices.contains(value) else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(items[value].id, anchor: .center)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            if let chooser {
                chooserView(chooser)
                    .zIndex(2)
            }

            if confirmClean {
                ControllerConfirmOverlay(
                    title: "Clean intermediate build cache?",
                    message: "Everything in \(AppPaths.displayPath(AppPaths.work)) is deleted. The next build starts from the beginning.",
                    confirmLabel: "Clean",
                    onConfirm: {
                        do {
                            let freed = try builds.cleanCache()
                            app.showToast("Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)).", style: .success)
                        } catch {
                            app.showToast(error.localizedDescription, style: .error)
                        }
                        confirmClean = false
                    },
                    onCancel: { confirmClean = false }
                )
                .zIndex(3)
            }
        }
        .onAppear {
            controller.pushScreen(AppSection.settings.screenID)
            audio.refresh()
            display.refresh()
            system.refreshLoginStatus()
        }
        .onDisappear { controller.popScreen(AppSection.settings.screenID) }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen(AppSection.settings.screenID) else { return }
            handle(input)
        }
        .onChange(of: items.count) { _, count in
            selected = count == 0 ? 0 : min(selected, count - 1)
        }
    }

    private var items: [SettingsItem] {
        var result: [SettingsItem] = []
        result.append(SettingsItem(id: "theme", group: "Appearance", title: "Theme", subtitle: "Accent and backdrop", value: settings.value.theme.displayName, symbol: "paintpalette.fill", action: .cycleTheme, kind: .adjust))
        result.append(toggleItem("fullscreen", group: "Appearance", title: "Fullscreen", subtitle: "TV mode window", symbol: "rectangle.inset.filled", toggle: .fullscreen, value: settings.value.fullscreen))
        result.append(toggleItem("sounds", group: "Appearance", title: "UI sounds", subtitle: "Soft tones for navigation", symbol: "speaker.wave.2.fill", toggle: .sounds, value: settings.value.soundsEnabled))
        result.append(toggleItem("haptics", group: "Appearance", title: "Controller haptics", subtitle: "A tick for each move", symbol: "waveform.path", toggle: .haptics, value: settings.value.hapticsEnabled))

        result.append(SettingsItem(id: "library-folder", group: "Library & Storage", title: "Game library", subtitle: settings.value.libraryDirectory, symbol: "folder.fill", action: .chooseFolder(.library), kind: .choice))
        result.append(SettingsItem(id: "rescan", group: "Library & Storage", title: "Rescan library", subtitle: "Read apps again", symbol: "arrow.clockwise", action: .rescanLibrary))
        result.append(toggleItem("online-metadata", group: "Library & Storage", title: "Online metadata", subtitle: "Banners and covers from TitleDB", symbol: "globe", toggle: .onlineMetadata, value: settings.value.onlineMetadata))
        result.append(SettingsItem(id: "nup-folder", group: "Library & Storage", title: "NUP watch folder", subtitle: settings.value.nupWatchDirectory, symbol: "shippingbox.fill", action: .chooseFolder(.nup), kind: .choice))
        result.append(toggleItem("watch-folder", group: "Library & Storage", title: "Watch for NUPs", subtitle: "Queue new builds automatically", symbol: "eye.fill", toggle: .watchFolder, value: settings.value.watchNupFolder))
        result.append(SettingsItem(id: "clean-cache", group: "Library & Storage", title: "Clean intermediate build cache", subtitle: AppPaths.displayPath(AppPaths.work), symbol: "trash.slash.fill", action: .cleanCache, kind: .destructive))

        result.append(SettingsItem(id: "nxnative-folder", group: "nxnative", title: "nxnative checkout", subtitle: settings.value.nxnativePath, symbol: "chevron.left.forwardslash.chevron.right", action: .chooseFolder(.nxnative), kind: .choice))
        result.append(toggleItem("auto-prepare", group: "nxnative", title: "Auto-prepare builds", subtitle: "Pull nxnative and set up its Python tools at launch and before builds", symbol: "bolt.horizontal.circle", toggle: .autoPrepare, value: settings.value.autoPrepareBuilds))
        result.append(SettingsItem(id: "prepare-env", group: "nxnative", title: "Update nxnative and tools", subtitle: builds.environmentMessage ?? "Pull, create the Python venv and install nxnative's tools", value: builds.lastEnvironment?.commit, symbol: "arrow.down.circle.fill", action: .prepareEnvironment))
        if !builds.rebuildSuggestions.isEmpty {
            result.append(SettingsItem(id: "rebuild-suggested", group: "nxnative", title: "Rebuild \(builds.rebuildSuggestions.count) game\(builds.rebuildSuggestions.count == 1 ? "" : "s")", subtitle: "Their last build is older than this nxnative code or shader chain", symbol: "arrow.clockwise.circle.fill", action: .rebuildSuggested, kind: .destructive))
        }

        for pad in controller.pads {
            result.append(SettingsItem(id: "pad-\(pad.id)", group: "Controllers", title: "P\(pad.playerNumber) · \(pad.name)", subtitle: "◀ ▶ changes its slot", value: pad.batteryText ?? "Wired", symbol: pad.symbol, action: .movePad(pad.id), kind: .adjust))
        }
        if controller.pads.isEmpty {
            result.append(SettingsItem(id: "no-pads", group: "Controllers", title: "No controller connected", subtitle: "Connect one to reorder P1–P4", symbol: "gamecontroller", action: .openSupport, kind: .info))
        }
        result.append(toggleItem("face-swap", group: "Controllers", title: "Swap face buttons", subtitle: "Nintendo A/B and X/Y layout", symbol: "arrow.left.arrow.right", toggle: .faceSwap, value: settings.value.swapFaceButtons))
        result.append(toggleItem("captures", group: "Controllers", title: "Controller captures", subtitle: "Capture button: screenshot or a 30-second clip", symbol: "camera.fill", toggle: .capture, value: settings.value.captureEnabled))

        result.append(SettingsItem(id: "audio", group: "Display & Audio", title: "Audio output", subtitle: audio.current?.uid ?? "Follow the system", value: audio.current?.name ?? "System", symbol: "speaker.wave.2.fill", action: .chooseAudio, kind: .choice))
        result.append(toggleItem("external-fullscreen", group: "Display & Audio", title: "Fullscreen on the TV", subtitle: "Use the external display when one is connected", symbol: "tv.fill", toggle: .externalFullscreen, value: settings.value.externalDisplayFullscreen))
        result.append(toggleItem("lock-refresh", group: "Display & Audio", title: "Lock the highest refresh rate", subtitle: "Keep the current resolution", symbol: "speedometer", toggle: .lockRefresh, value: settings.value.lockRefreshRate))
        if let external = display.externalDisplay {
            result.append(SettingsItem(id: "display-mode", group: "Display & Audio", title: "Display mode", subtitle: external.name, value: external.currentMode?.title ?? "Default", symbol: "rectangle.on.rectangle", action: .chooseDisplayMode, kind: .choice))
        } else {
            result.append(SettingsItem(id: "no-display", group: "Display & Audio", title: "No external display", subtitle: "Connect a TV or monitor for display modes", symbol: "tv.slash", action: .openSupport, kind: .info))
        }

        result.append(toggleItem("keep-awake", group: "System", title: "Keep the Mac awake", subtitle: "While a game runs or a build is active", symbol: "cup.and.saucer.fill", toggle: .keepAwake, value: settings.value.keepAwake))
        result.append(toggleItem("launch-login", group: "System", title: "Launch at Login", subtitle: system.loginStatusText, symbol: "power", toggle: .launchAtLogin, value: system.launchAtLogin))
        result.append(SettingsItem(id: "login-items", group: "System", title: "Open Login Items settings", subtitle: "macOS may ask for approval", symbol: "gearshape.2.fill", action: .openLoginItems))
        result.append(SettingsItem(id: "support", group: "System", title: "Open nxshell support folder", subtitle: AppPaths.displayPath(AppPaths.support), symbol: "folder.fill", action: .openSupport))
        result.append(SettingsItem(id: "logs", group: "System", title: "Open logs", subtitle: AppPaths.displayPath(AppPaths.logs), symbol: "doc.text.fill", action: .openLogs))

        result.append(SettingsItem(id: "version", group: "About", title: "nxshell", subtitle: "Unified macOS console launcher for nxnative", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development", symbol: "gamecontroller.fill", action: .openLicense, kind: .info))
        result.append(SettingsItem(id: "license", group: "About", title: "License", subtitle: "MIT · third-party notices included", value: "View", symbol: "doc.text", action: .openLicense))
        return result
    }

    private func toggleItem(_ id: String, group: String, title: String, subtitle: String, symbol: String, toggle: SettingsToggle, value: Bool) -> SettingsItem {
        SettingsItem(id: id, group: group, title: title, subtitle: subtitle, value: value ? "On" : "Off", symbol: symbol, action: .toggle(toggle), kind: .toggle)
    }

    private func handle(_ input: ConsoleInput) {
        guard !app.isGameRunning else { return }
        pointerSelection = false
        let rows = items
        switch input {
        case .up:
            selected = max(0, selected - 1)
        case .down:
            if !rows.isEmpty { selected = min(rows.count - 1, selected + 1) }
        case .left:
            if rows.indices.contains(selected) { activate(rows[selected], direction: -1) }
        case .right, .confirm:
            if rows.indices.contains(selected) { activate(rows[selected], direction: 1) }
        case .tertiary:
            settings.update { $0.theme = nextTheme($0.theme, direction: 1) }
        default:
            break
        }
    }

    private func activate(_ item: SettingsItem, direction: Int) {
        switch item.action {
        case .toggle(let toggle):
            toggleSetting(toggle)
        case .cycleTheme:
            settings.update { $0.theme = nextTheme($0.theme, direction: direction) }
        case .chooseFolder(let target):
            chooser = .folder(target)
        case .chooseAudio:
            audio.refresh()
            chooser = .audio
        case .chooseDisplayMode:
            display.refresh()
            chooser = .displayMode
        case .movePad(let id):
            controller.movePad(id, by: direction)
        case .rescanLibrary:
            Task {
                await app.library.scan()
                app.showToast("Library refreshed.", style: .success)
            }
        case .prepareEnvironment:
            Task {
                let result = await builds.prepareEnvironment(pull: true)
                switch result {
                case .success(let status):
                    app.showToast(status.summary, style: status.warning == nil ? .success : .info)
                case .failure(let error):
                    app.showToast("Build environment: \(error.localizedDescription)", style: .error)
                }
            }
        case .rebuildSuggested:
            let count = builds.rebuildSuggestions.count
            builds.rebuildSuggestedGames()
            app.showToast("Queued \(count) rebuild\(count == 1 ? "" : "s").", style: .success)
        case .cleanCache:
            confirmClean = true
        case .openSupport:
            try? FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
            app.reveal(AppPaths.support)
        case .openLogs:
            try? FileManager.default.createDirectory(at: AppPaths.logs, withIntermediateDirectories: true)
            app.reveal(AppPaths.logs)
        case .openLoginItems:
            system.openLoginItemsSettings()
        case .openLicense:
            if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
                app.reveal(url)
            } else {
                app.reveal(AppPaths.support)
            }
        }
    }

    private func toggleSetting(_ toggle: SettingsToggle) {
        switch toggle {
        case .fullscreen:
            settings.update { $0.fullscreen.toggle() }
        case .sounds:
            settings.update { $0.soundsEnabled.toggle() }
        case .haptics:
            settings.update { $0.hapticsEnabled.toggle() }
        case .keepAwake:
            settings.update { $0.keepAwake.toggle() }
        case .onlineMetadata:
            settings.update { $0.onlineMetadata.toggle() }
        case .capture:
            settings.update { $0.captureEnabled.toggle() }
        case .externalFullscreen:
            settings.update { $0.externalDisplayFullscreen.toggle() }
        case .lockRefresh:
            settings.update { $0.lockRefreshRate.toggle() }
        case .watchFolder:
            settings.update { $0.watchNupFolder.toggle() }
        case .autoPrepare:
            settings.update { $0.autoPrepareBuilds.toggle() }
            if settings.value.autoPrepareBuilds {
                prepareEnvironmentIfNeeded()
            }
        case .faceSwap:
            settings.update { $0.swapFaceButtons.toggle() }
        case .launchAtLogin:
            system.setLaunchAtLogin(!system.launchAtLogin)
            settings.update { $0.launchAtLogin = system.launchAtLogin }
            if let error = system.lastError {
                app.showToast(error, style: .error)
            }
        }
    }

    private func prepareEnvironmentIfNeeded() {
        guard settings.value.autoPrepareBuilds else { return }
        Task {
            let result = await builds.prepareEnvironment(pull: true)
            switch result {
            case .success(let status):
                app.showToast(status.summary, style: status.warning == nil ? .success : .info)
            case .failure(let error):
                app.showToast("Build environment: \(error.localizedDescription)", style: .error)
            }
        }
    }

    private func nextTheme(_ current: ShellTheme, direction: Int) -> ShellTheme {
        let all = ShellTheme.allCases
        guard let index = all.firstIndex(of: current) else { return .midnight }
        return all[(index + direction + all.count) % all.count]
    }

    @ViewBuilder
    private func chooserView(_ chooser: SettingsChooser) -> some View {
        switch chooser {
        case .folder(let target):
            FolderBrowserOverlay(
                start: startFolder(target),
                title: target.title,
                onChoose: { url in
                    switch target {
                    case .library: settings.update { $0.libraryDirectory = AppPaths.displayPath(url) }
                    case .nxnative: settings.update { $0.nxnativePath = AppPaths.displayPath(url) }
                    case .nup: settings.update { $0.nupWatchDirectory = AppPaths.displayPath(url) }
                    }
                    self.chooser = nil
                    if target == .nxnative {
                        prepareEnvironmentIfNeeded()
                    }
                    Task { await app.library.scan() }
                },
                onClose: { self.chooser = nil }
            )
        case .audio:
            ControllerChoiceOverlay(
                title: "Audio Output",
                items: audio.outputs.map {
                    ChoiceItem(id: String($0.id), title: $0.name, subtitle: "\($0.channels) channel\($0.channels == 1 ? "" : "s")", isSelected: $0.isDefault)
                },
                selectedID: audio.outputs.first(where: \.isDefault).map { String($0.id) },
                onSelect: { item in
                    if let output = audio.outputs.first(where: { String($0.id) == item.id }) {
                        audio.select(output)
                    }
                },
                onClose: { self.chooser = nil }
            )
        case .displayMode:
            let external = display.externalDisplay
            ControllerChoiceOverlay(
                title: "Display Mode",
                items: (external?.modes ?? []).map {
                    ChoiceItem(id: $0.id, title: $0.title, subtitle: $0.refreshText, isSelected: $0.isCurrent)
                },
                selectedID: external?.currentMode?.id,
                onSelect: { item in
                    if let external, let mode = external.modes.first(where: { $0.id == item.id }) {
                        display.setMode(mode, on: external.id)
                    }
                },
                onClose: { self.chooser = nil }
            )
        }
    }

    private func startFolder(_ target: FolderTarget) -> URL {
        let path: String
        switch target {
        case .library: path = settings.value.libraryDirectory
        case .nxnative: path = settings.value.nxnativePath
        case .nup: path = settings.value.nupWatchDirectory
        }
        let url = AppPaths.expanded(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : AppPaths.home
    }
}

private struct ChoiceItem: Identifiable, Equatable {
    let id: String
    let title: String
    var subtitle: String?
    var isSelected = false
}

private struct ControllerChoiceOverlay: View {
    let title: String
    let items: [ChoiceItem]
    let onSelect: (ChoiceItem) -> Void
    let onClose: () -> Void

    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @State private var index: Int

    private var theme: ConsoleTheme { settings.value.theme.console }

    init(title: String, items: [ChoiceItem], selectedID: String?, onSelect: @escaping (ChoiceItem) -> Void, onClose: @escaping () -> Void) {
        self.title = title
        self.items = items
        self.onSelect = onSelect
        self.onClose = onClose
        _index = State(initialValue: items.firstIndex { $0.id == selectedID } ?? 0)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.text)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                ActionRow(
                                    symbol: item.isSelected ? "checkmark.circle.fill" : "circle",
                                    title: item.title,
                                    subtitle: item.subtitle,
                                    value: item.isSelected ? "Current" : nil,
                                    focused: index == i,
                                    theme: theme
                                )
                                .id(item.id)
                                .onTapGesture {
                                    index = i
                                    onSelect(item)
                                    onClose()
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: index) { _, value in
                        guard items.indices.contains(value) else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(items[value].id, anchor: .center)
                        }
                    }
                }
                HintChip(glyph: controller.glyphs.back, label: "Close", theme: theme)
            }
            .padding(24)
            .frame(width: 620).frame(maxHeight: 560)
            .consolePanel(theme, radius: 16)
        }
        .onAppear { controller.pushScreen("settings-choice") }
        .onDisappear { controller.popScreen("settings-choice") }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("settings-choice") else { return }
            switch input {
            case .up: index = max(0, index - 1)
            case .down: if !items.isEmpty { index = min(items.count - 1, index + 1) }
            case .confirm:
                if items.indices.contains(index) {
                    onSelect(items[index])
                    onClose()
                }
            case .back:
                onClose()
            default: break
            }
        }
    }
}

private struct FolderEntry: Identifiable {
    enum Kind {
        case use
        case parent
        case folder
    }

    let id: String
    let title: String
    let url: URL
    let kind: Kind
}

private struct FolderBrowserOverlay: View {
    let title: String
    let onChoose: (URL) -> Void
    let onClose: () -> Void

    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @State private var current: URL
    @State private var entries: [FolderEntry] = []
    @State private var index = 0

    private var theme: ConsoleTheme { settings.value.theme.console }

    init(start: URL, title: String, onChoose: @escaping (URL) -> Void, onClose: @escaping () -> Void) {
        self.title = title
        self.onChoose = onChoose
        self.onClose = onClose
        _current = State(initialValue: start)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 20, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.text)
                    Text(AppPaths.displayPath(current))
                        .font(.system(size: 12, weight: .regular, design: .monospaced))
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                                ActionRow(
                                    symbol: entry.kind == .use ? "checkmark.circle.fill" : entry.kind == .parent ? "arrow.up.circle.fill" : "folder.fill",
                                    title: entry.title,
                                    subtitle: entry.kind == .folder ? entry.url.lastPathComponent : nil,
                                    focused: index == i,
                                    theme: theme
                                )
                                .id(entry.id)
                                .onTapGesture {
                                    index = i
                                    open(entry)
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: index) { _, value in
                        guard entries.indices.contains(value) else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(entries[value].id, anchor: .center)
                        }
                    }
                }
                HStack(spacing: 8) {
                    HintChip(glyph: controller.glyphs.confirm, label: "Open / Choose", theme: theme)
                    HintChip(glyph: controller.glyphs.back, label: "Close", theme: theme)
                }
            }
            .padding(24)
            .frame(width: 720).frame(maxHeight: 560)
            .consolePanel(theme, radius: 16)
        }
        .onAppear {
            controller.pushScreen("folder-browser")
            load()
        }
        .onDisappear { controller.popScreen("folder-browser") }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("folder-browser") else { return }
            switch input {
            case .up: index = max(0, index - 1)
            case .down: if !entries.isEmpty { index = min(entries.count - 1, index + 1) }
            case .confirm:
                if entries.indices.contains(index) { open(entries[index]) }
            case .back:
                onClose()
            default: break
            }
        }
    }

    private func open(_ entry: FolderEntry) {
        switch entry.kind {
        case .use:
            onChoose(current)
        case .parent, .folder:
            current = entry.url
            load()
        }
    }

    private func load() {
        var next: [FolderEntry] = [FolderEntry(id: "use", title: "Use this folder", url: current, kind: .use)]
        let parent = current.deletingLastPathComponent()
        if parent.path != current.path {
            next.append(FolderEntry(id: "parent-\(parent.path)", title: "Up", url: parent, kind: .parent))
        }
        let urls = (try? FileManager.default.contentsOfDirectory(at: current, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        next.append(contentsOf: folders.map { FolderEntry(id: $0.path, title: $0.lastPathComponent, url: $0, kind: .folder) })
        entries = next
        index = 0
    }
}
