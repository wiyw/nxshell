# nxshell architecture

nxshell is a Swift Package with two main targets:

```text
NXShellCore   managers, models, process execution, persistence
nxshell       SwiftUI app, theme, views and app-level coordination
NXShellCoreTests  Swift Testing tests for the core
```

`Package.swift` sets the minimum platform to macOS 26.6 and builds in Swift 5 language mode.
`Makefile` turns the SwiftPM executable into `dist/nxshell.app`, copies `Info.plist`, the icon
and the notices, and signs it ad hoc with `Resources/nxshell.entitlements`.

## Composition

`AppModel` is the app-level coordinator. It owns one instance of each manager and injects them
into the SwiftUI environment:

- `SettingsStore` reads and writes `settings.json`.
- `LibraryStore` scans game apps and imports finished builds.
- `GameConfigManager` manages per-game settings, environment files and game sessions.
- `BuildManager` owns the serial build queue.
- `ControllerHub` owns GameController input, pads, chords and haptics.
- `AudioManager` and `DisplayManager` wrap Core Audio and Core Graphics.
- `CaptureManager` and `MediaLibrary` handle ScreenCaptureKit output.
- `MetadataService` caches TitleDB metadata and artwork.
- `DiagnosticsService` builds crash reports and issue bundles.
- `SystemManager` handles login items.

Views observe the specific manager they need through `@EnvironmentObject`. `AppModel` also
mirrors a few cross-cutting values, such as the active game session and the current selection.

## Navigation

`ControllerHub` publishes normalized `ConsoleInput` events. It also keeps a stack of screen
identifiers. Each screen pushes its identifier on appear and pops it on disappear, so only the
top screen handles input.

Every screen keeps its own focus index and handles D-pad, confirm and back. Views filter events
with `controller.isTopScreen(id)`. Overlays such as game details, logs, choosers and
confirmations push their own identifier, which blocks the screen underneath.

Keyboard events are mapped into the same `ConsoleInput` stream by `KeyboardMonitor`. Mouse
interaction is handled by SwiftUI buttons and tap gestures.

## Build flow

1. `BuildManager.enqueue` turns a URL into a `BuildInput` and appends a `BuildJob`.
2. The first queued job starts. `prepareEnvironment` ensures nxnative and its Python tools are
   ready.
3. `preflight` checks the input layout, Xcode, Metal, Python, supporting tools and disk space.
4. `ChildProcess.spawn` starts `/usr/bin/env <python> build_ipa_from_nsp.py ...` in a new POSIX
   process group (`POSIX_SPAWN_SETPGROUP`).
5. Stdout and stderr are streamed into an `AsyncStream`. `BuildOutputReader` parses the JSON
   progress events and updates the job's progress, warnings and log.
6. Cancel sends `SIGTERM` to the process group; remaining children are killed after five
   seconds.
7. On exit 0, the built `.app` is handed to `LibraryStore`; `AppModel` then syncs the new
   game's metadata with `MetadataService`.

The queue is strictly FIFO. `BuildManager` persists a small history so an nxnative update can
suggest which previously built games to rebuild.

## Game launch flow

`GameConfigManager.launch`:

1. Resolves the active save profile and creates its save folder.
2. Snapshots the save when mods or cheats are enabled.
3. Builds the launch environment: `DM_LAUNCHER=0`, an optional `DM_SAVE`, an optional
   `DM_USER`, per-launch overrides, the controller remap and `DM_EVENTS`.
4. Starts the game's `Contents/MacOS/nxnative` as a child process.
5. Streams the game's output to a session log.
6. On exit, records playtime, releases the sleep lock and passes the session to
   `DiagnosticsService`.

Saved choices live in the game's own preferences domain under `launcher.<ENV>`. The precedence
is launch environment, `env.txt`, bundle `dm/env.txt`, saved choice, then the tested default.

## Persistence

| Store | Location |
|---|---|
| App settings | `~/Library/Application Support/nxshell/settings.json` |
| Playtime | `.../nxshell/playtime.json` |
| Build history | `.../nxshell/build-history.json` |
| Build work folders | `.../nxshell/work/<title ID>/` |
| Metadata and artwork | `.../nxshell/metadata/` |
| Media | `.../nxshell/media/` |
| Save snapshots | `.../nxshell/snapshots/<title ID>/` |
| Session events and logs | `.../nxshell/sessions/`, `~/Library/Logs/nxshell/` |
| Player profile registry | `~/Library/Application Support/nxnative/<title ID>/profiles/nxshell-registry.json` |

Writes use atomic replacement where a partial file would be dangerous.

## Process execution

`ChildProcess` is a small `posix_spawn` wrapper:

- stdin is inherited; stdout and stderr are pipes.
- The child gets its own process group.
- Output is split into lines and delivered to escaping callbacks.
- `wait()` reaps the child once and reports exit status or terminating signal.
- `terminate()` signals the group and escalates to `SIGKILL` after a grace period.

Builds and games both use it, so cancel and the in-game exit chord stop a whole process tree.

## UI system

`ConsoleTheme` is a neutral graphite ramp with one theme accent, three text roles, hairline
borders and semantic danger/success colors. `ShellTheme` selects the accent; the surfaces stay
neutral.

Reusable views live in `Components.swift`: the NX mark, buttons, hints, rows, covers, panels,
progress bars, toasts and confirmation overlays. Screens are split by purpose:

- `LibraryView` and `GameDetailView`
- `BuildsView`
- `MediaGalleryView`
- `SettingsView`
- `ConsoleRootView` for the top bar, section switching and global hints

The library is a fullscreen horizontal rail. The selected game's art fills the backdrop and the
rail scrolls it into the centre. The rest of the interface uses the same quiet surfaces and one
accent.

`WindowConfigurator` fills the chosen display with a frameless window and auto-hidden menu bar
and Dock instead of entering a native macOS full-screen Space. That keeps the launcher in place
when a game opens and when it returns.

## Entitlements and privacy

The app is not sandboxed (`com.apple.security.app-sandbox` is false), so it can spawn processes,
write to nxnative's Application Support folders and use ScreenCaptureKit. `Info.plist` carries
the Bluetooth, microphone and local-network usage strings macOS attributes to the parent app when
it starts a game as a child.

nxshell sends no telemetry. Metadata is fetched only when online metadata is on. Crash bundles
are written locally and never uploaded.

## Licensing

nxshell is MIT licensed. `THIRD_PARTY_NOTICES.md` records the MIT notices of the projects used as
references and the Unslop attribution. nxLaunch is GPL-3.0; it is used only as a behavioural
reference, with no GPL source copied into nxshell.
