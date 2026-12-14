import NXShellCore
import SwiftUI
import UniformTypeIdentifiers

struct BuildsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var builds: BuildManager

    @State private var selected = 0
    @State private var pointerSelection = false
    @State private var logJobID: UUID?
    @State private var adding = false
    @State private var dropTargeted = false

    private var theme: ConsoleTheme { settings.value.theme.console }

    var body: some View {
        ZStack {
            HStack(alignment: .top, spacing: 16) {
                queuePanel
                detailPanel
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)

            if let logJobID {
                BuildLogOverlay(jobID: logJobID, onClose: { self.logJobID = nil })
                    .zIndex(2)
            }

            if adding {
                BuildFileBrowserOverlay(
                    start: settings.value.nupWatchURL,
                    onAdd: { url in
                        let added = builds.enqueue([url])
                        if added.isEmpty {
                            app.showToast("That build is already queued.", style: .info)
                        } else {
                            app.showToast("Queued \(added.count) build\(added.count == 1 ? "" : "s").", style: .success)
                            if let first = builds.jobs.firstIndex(where: { added.contains($0.id) }) {
                                selected = first
                            }
                        }
                        adding = false
                    },
                    onClose: { adding = false }
                )
                .zIndex(3)
            }
        }
        .onAppear { controller.pushScreen(AppSection.builds.screenID) }
        .onDisappear { controller.popScreen(AppSection.builds.screenID) }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen(AppSection.builds.screenID) else { return }
            handle(input)
        }
        .onChange(of: builds.jobs.count) { _, count in
            selected = count == 0 ? 0 : min(selected, count - 1)
        }
    }

    private var queuePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build Queue")
                        .font(.system(size: 28, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.text)
                    Text(queueSubtitle)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.textMuted)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        adding = true
                    } label: {
                        Label("Add", systemImage: "plus.rectangle.on.folder")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .foregroundStyle(theme.text)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))

                    Button {
                        setupEnvironment()
                    } label: {
                        Label("Setup", systemImage: "wrench.and.screwdriver")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .foregroundStyle(theme.text)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))

                    Button {
                        scanFolder()
                    } label: {
                        Label("Scan NUPs", systemImage: "folder.badge.plus")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .foregroundStyle(theme.text)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
                }
            }

            if builds.jobs.isEmpty {
                dropEmpty
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 8) {
                            ForEach(Array(builds.jobs.enumerated()), id: \.element.id) { index, job in
                                jobRow(job, index: index)
                                    .id(job.id)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: selected) { _, value in
                        guard !pointerSelection, builds.jobs.indices.contains(value) else { return }
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(builds.jobs[value].id, anchor: .center)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                HintChip(glyph: controller.glyphs.confirm, label: "Log", theme: theme)
                HintChip(glyph: controller.glyphs.menu, label: "Add", theme: theme)
                HintChip(glyph: controller.glyphs.options, label: "Setup", theme: theme)
                HintChip(glyph: controller.glyphs.secondary, label: "Cancel", theme: theme)
                HintChip(glyph: controller.glyphs.tertiary, label: "Scan", theme: theme)
                Spacer()
                if builds.jobs.contains(where: { !$0.state.isActive && $0.state != .queued }) {
                    Button("Clear finished") { builds.clearFinished() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.textMuted)
                }
            }
            .padding(.top, 3)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .consolePanel(theme, radius: 16)
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(dropTargeted ? theme.accent : .clear, lineWidth: 1.5)
        )
    }

    private var queueSubtitle: String {
        if let active = builds.activeJob {
            let position = builds.activePosition ?? 1
            let total = builds.activeTotal
            return "Building \(position) of \(max(total, 1)) · \(active.displayName)"
        }
        return "\(builds.jobs.count) job\(builds.jobs.count == 1 ? "" : "s") · drop .nup files or dump folders"
    }

    private var dropEmpty: some View {
        VStack(spacing: 12) {
            Image(systemName: dropTargeted ? "arrow.down.circle.fill" : "shippingbox.and.arrow.backward.fill")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(dropTargeted ? theme.accent : theme.textMuted)
            Text("Drop a .nup or a dump folder")
                .font(.system(size: 18, weight: .medium, design: .rounded))
                .foregroundStyle(theme.text)
            Text("A dump folder holds base/ or updates/. Builds run one at a time; the finished .app goes into \(settings.value.libraryDirectory).")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(theme.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 390)
            HStack(spacing: 8) {
                Button("Choose file or folder") { adding = true }
                    .buttonStyle(PressableButtonStyle())
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .foregroundStyle(theme.backgroundTop)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.text))

                Button("Scan \(AppPaths.displayPath(settings.value.nupWatchURL))") { scanFolder() }
                    .buttonStyle(PressableButtonStyle())
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .foregroundStyle(theme.text)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func jobRow(_ job: BuildJob, index: Int) -> some View {
        let focused = selected == index
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon(for: job.state))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(color(for: job.state))
                    .frame(width: 22)
                Text(job.displayName)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer()
                Text(job.state.title)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(color(for: job.state))
            }
            if let progress = job.progress {
                ProgressBar(fraction: progress.fraction, color: color(for: job.state), height: 4)
                Text(progress.summary)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            } else {
                Text(job.input.url.path)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.textMuted)
                    .lineLimit(1)
            }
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
            logJobID = job.id
        }
    }

    @ViewBuilder
    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if builds.jobs.indices.contains(selected) {
                let job = builds.jobs[selected]
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.displayName)
                            .font(.system(size: 20, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.text)
                        Text(job.titleID)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                    }
                    Spacer()
                    StatusBadge(text: job.state.title, color: color(for: job.state), symbol: icon(for: job.state))
                }

                if let progress = job.progress {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(progress.title)
                                .font(.system(size: 14, weight: .medium, design: .rounded))
                                .foregroundStyle(theme.text)
                            Spacer()
                            Text(progress.percent.map { "\($0)%" } ?? "…")
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                                .foregroundStyle(theme.accent)
                        }
                        ProgressBar(fraction: progress.fraction, color: theme.accent, height: 4)
                        if let count = progress.count {
                            Text(count)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.03)))
                }

                if !job.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionLabel(text: "Warnings", theme: theme)
                        ForEach(job.warnings, id: \.self) { warning in
                            Text("⚠ \(warning)")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(theme.danger)
                        }
                    }
                }

                if let error = job.errorMessage {
                    Text(error)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(theme.danger)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(theme.danger.opacity(0.12)))
                }

                SectionLabel(text: "Latest output", theme: theme)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(job.log.suffix(16).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10, weight: .regular, design: .monospaced))
                                .foregroundStyle(theme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: .infinity)

                HStack(spacing: 8) {
                    if job.state.isActive || job.state == .queued {
                        Button("Cancel build") { builds.cancel(job.id) }
                            .buttonStyle(.plain)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .foregroundStyle(theme.danger)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.danger.opacity(0.10)))
                    }
                    Button("Open log") { logJobID = job.id }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .foregroundStyle(theme.text)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surfaceRaised))
                    Spacer()
                    if let output = job.outputURL {
                        Button("Show in Finder") { app.reveal(output) }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.textMuted)
                    }
                }
            } else {
                EmptyStateView(symbol: "hammer.fill", title: "Nothing selected", message: "Drop a NUP on the queue to start a build.", theme: theme)
            }
        }
        .padding(20)
        .frame(width: 520)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .consolePanel(theme, radius: 16)
    }

    private func handle(_ input: ConsoleInput) {
        guard !app.isGameRunning else { return }
        pointerSelection = false
        let count = builds.jobs.count
        switch input {
        case .up:
            if count > 0 { selected = max(0, selected - 1) }
        case .down:
            if count > 0 { selected = min(count - 1, selected + 1) }
        case .confirm:
            if builds.jobs.indices.contains(selected) {
                logJobID = builds.jobs[selected].id
            } else {
                scanFolder()
            }
        case .secondary:
            if builds.jobs.indices.contains(selected) {
                builds.cancel(builds.jobs[selected].id)
            }
        case .tertiary:
            scanFolder()
        case .options:
            setupEnvironment()
        case .menu:
            adding = true
        default:
            break
        }
    }

    private func setupEnvironment() {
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

    private func scanFolder() {
        let folder = settings.value.nupWatchURL
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let inputs = urls.filter {
            $0.pathExtension.lowercased() == "nup" || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        if inputs.isEmpty {
            app.showToast("No .nup files or dump folders in \(AppPaths.displayPath(folder)).", style: .error)
        } else {
            let added = builds.enqueue(inputs)
            app.showToast("Queued \(added.count) build\(added.count == 1 ? "" : "s").", style: .success)
            if let first = builds.jobs.firstIndex(where: { added.contains($0.id) }) {
                selected = first
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    builds.enqueue([url])
                }
            }
        }
        return true
    }

    private func icon(for state: BuildState) -> String {
        switch state {
        case .queued: "clock.fill"
        case .checking: "checklist"
        case .running: "hammer.fill"
        case .importing: "square.and.arrow.down.fill"
        case .succeeded: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .cancelled: "slash.circle.fill"
        }
    }

    private func color(for state: BuildState) -> Color {
        switch state {
        case .queued: theme.textMuted
        case .checking: theme.accent
        case .running: theme.accent
        case .importing: theme.success
        case .succeeded: theme.success
        case .failed: theme.danger
        case .cancelled: theme.textMuted
        }
    }
}

private struct BuildBrowserEntry: Identifiable {
    enum Kind {
        case addFolder
        case parent
        case folder
        case nup
    }

    let id: String
    let title: String
    let subtitle: String?
    let url: URL
    let kind: Kind

    var symbol: String {
        switch kind {
        case .addFolder: "plus.rectangle.on.folder"
        case .parent: "arrow.up"
        case .folder: "folder"
        case .nup: "shippingbox"
        }
    }
}

private struct BuildFileBrowserOverlay: View {
    let start: URL
    let onAdd: (URL) -> Void
    let onClose: () -> Void

    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @State private var current: URL
    @State private var entries: [BuildBrowserEntry] = []
    @State private var index = 0

    private var theme: ConsoleTheme { settings.value.theme.console }

    init(start: URL, onAdd: @escaping (URL) -> Void, onClose: @escaping () -> Void) {
        self.start = start
        self.onAdd = onAdd
        self.onClose = onClose
        let folder = FileManager.default.fileExists(atPath: start.path) ? start : AppPaths.home
        _current = State(initialValue: folder)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add a build")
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
                                    symbol: entry.symbol,
                                    title: entry.title,
                                    subtitle: entry.subtitle,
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
                HStack(spacing: 16) {
                    HintChip(glyph: controller.glyphs.confirm, label: "Open", theme: theme)
                    HintChip(glyph: controller.glyphs.back, label: "Close", theme: theme)
                }
            }
            .padding(24)
            .frame(width: 720)
            .frame(maxHeight: 560)
            .consolePanel(theme, radius: 16)
        }
        .onAppear {
            controller.pushScreen("build-add")
            load()
        }
        .onDisappear { controller.popScreen("build-add") }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("build-add") else { return }
            switch input {
            case .up: index = max(0, index - 1)
            case .down: if !entries.isEmpty { index = min(entries.count - 1, index + 1) }
            case .confirm:
                if entries.indices.contains(index) { open(entries[index]) }
            case .back:
                onClose()
            default:
                break
            }
        }
    }

    private func open(_ entry: BuildBrowserEntry) {
        switch entry.kind {
        case .addFolder:
            onAdd(current)
        case .nup:
            onAdd(entry.url)
        case .parent, .folder:
            current = entry.url
            load()
        }
    }

    private func load() {
        var next: [BuildBrowserEntry] = [
            BuildBrowserEntry(id: "add-\(current.path)", title: "Add this folder", subtitle: "Use a folder holding base/ or updates/", url: current, kind: .addFolder)
        ]
        let parent = current.deletingLastPathComponent()
        if parent.path != current.path {
            next.append(BuildBrowserEntry(id: "parent-\(parent.path)", title: "Up", subtitle: parent.lastPathComponent, url: parent, kind: .parent))
        }
        let urls = (try? FileManager.default.contentsOfDirectory(at: current, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let nupFiles = urls.filter { $0.pathExtension.lowercased() == "nup" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        next.append(contentsOf: folders.map {
            BuildBrowserEntry(id: $0.path, title: $0.lastPathComponent, subtitle: "Folder", url: $0, kind: .folder)
        })
        next.append(contentsOf: nupFiles.map {
            BuildBrowserEntry(id: $0.path, title: $0.lastPathComponent, subtitle: "NUP file", url: $0, kind: .nup)
        })
        entries = next
        index = 0
    }
}

private struct BuildLogOverlay: View {
    let jobID: UUID
    let onClose: () -> Void

    @EnvironmentObject private var controller: ControllerHub
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var builds: BuildManager

    private var theme: ConsoleTheme { settings.value.theme.console }
    private var job: BuildJob? { builds.jobs.first { $0.id == jobID } }

    var body: some View {
        ZStack {
            Color.black.opacity(0.76).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job?.displayName ?? "Build log")
                            .font(.system(size: 20, weight: .medium, design: .rounded))
                            .foregroundStyle(theme.text)
                        Text(job?.progress?.summary ?? job?.state.title ?? "")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let progress = job?.progress {
                        Text(progress.percent.map { "\($0)%" } ?? "…")
                            .font(.system(size: 20, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.accent)
                    }
                }
                if let progress = job?.progress {
                    ProgressBar(fraction: progress.fraction, color: theme.accent, height: 4)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array((job?.log ?? []).enumerated()), id: \.offset) { index, line in
                                Text(line)
                                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                                    .foregroundStyle(theme.textMuted)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(index)
                            }
                        }
                        .padding(12)
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.20)))
                    .onAppear {
                        proxy.scrollTo((job?.log.count ?? 1) - 1, anchor: .bottom)
                    }
                    .onChange(of: job?.log.count ?? 0) { _, count in
                        proxy.scrollTo(max(0, count - 1), anchor: .bottom)
                    }
                }
                HStack {
                    HintChip(glyph: controller.glyphs.confirm, label: "Close", theme: theme)
                    Spacer()
                    Button("Close") { onClose() }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .foregroundStyle(theme.backgroundTop)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.text))
                }
            }
            .padding(24)
            .frame(maxWidth: 960, maxHeight: 700)
            .consolePanel(theme, radius: 16)
            .padding(24)
        }
        .onAppear { controller.pushScreen("build-log") }
        .onDisappear { controller.popScreen("build-log") }
        .onReceive(controller.inputs) { input in
            guard controller.isTopScreen("build-log") else { return }
            if input == .back || input == .menu || input == .confirm {
                onClose()
            }
        }
    }
}
