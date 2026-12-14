# nxshell

A controller-first macOS console launcher for games built with [nxnative](https://github.com/seedds/nxnative).

nxshell is the living-room front end: a fullscreen TV library, a serial build queue for `.nup` files and dump folders, per-game settings from each app's own `launcher.json`, mods and cheats, player profiles, save snapshots, controller capture, and crash bundles you can attach to an issue.

## Documentation

- [User guide](docs/USER-GUIDE.md): setup, dump layouts, library, builds, game details and troubleshooting.
- [Architecture](docs/ARCHITECTURE.md): targets, managers, data flow, persistence and process execution.
- [Development](docs/DEVELOPMENT.md): toolchain, build commands, conventions, testing and release notes.

## Requirements

- Apple silicon Mac running macOS 26.6 or later
- Xcode 27.2 (or the matching command line tools) with the Metal toolchain installed
- An nxnative checkout with `scripts/build_ipa_from_nsp.py`
- Games built as macOS apps with nxnative, usually in `~/Applications/nxnative`

nxshell never bundles game files, firmware, keys, shaders, or artwork. It launches the apps you built yourself.

## Build

```sh
make app      # dist/nxshell.app, ad-hoc signed with its entitlements
make run      # build and open it
make test     # Swift Testing suite
make verify   # release build with warnings as errors, then tests
make install  # copy to /Applications
```

`swift build` alone builds the executable. `make app` adds `Info.plist`, the icon, the usage descriptions, the notices, and the non-sandboxed entitlements.

## First run

1. Open **Settings** and set the game library, the nxnative checkout, and the NUP watch folder.
2. Allow the macOS prompts nxshell needs: Bluetooth for controllers, Screen Recording for captures, Input Monitoring if a controller or keyboard is not seen, Microphone or Local Network only when a game asks.
3. Put games in the library. nxshell reads any `.app` that carries an nxnative executable or an `org.nxnative.*` bundle ID.

## Features

### Library and shell

- Fullscreen TV grid with a live controller HUD, battery levels, themes, mouse/keyboard/controller input parity, and synthesized UI tones.
- P1-P4 slot order and face-button swap.
- Square artwork from each app icon, optional TitleDB banners and covers, local artwork overrides in `~/Library/Application Support/nxshell/metadata/<title ID>/`.
- Switch generation, frame-rate target and playtime badges.
- Core Audio output switcher, external display mode picker, refresh-rate locking, and Launch at Login through `SMAppService`.
- A Select + Start exit chord and a two-second Home hold while a game runs.

### Build queue

- Serial FIFO queue for dropped `.nup` files or dump folders, with "Building X of Y". A dump folder is `base/`, `updates/<version>/` and optional `dlc/`; an update-only dump is valid when its `updates/<version>/` holds the whole game.
- Pre-flight checks for `xcode-select`, the Metal toolchain, Python 3.12+, `zstd`, `make`, `glslangValidator`, and `input size × 2 + 10 GB` of free space.
- Runs `<nxnative>/scripts/build_ipa_from_nsp.py <input> --platform mac-app --work-dir <support>/work/<title ID> -o <library> --progress json` with nxshell's prepared Python environment in its own POSIX process group, so cancel kills child tools too.
- Parses the JSON event stream, keeps stderr and the per-game work logs, and imports a finished `.app`.
- Optional watcher for `~/Games/NUPs`, cache cleanup, automatic `git pull --ff-only` plus Python tool setup at launch and before builds, shader-chain change detection, and rebuild suggestions.

### Game configuration

- Starts games with `DM_LAUNCHER=0` and writes/reads `~/Library/Application Support/nxnative/<title ID>/env.txt`.
- Dynamically renders the app's `Contents/Resources/dm/launcher.json`, including choices, ranges, toggles, sections, `needs`, and tested defaults.
- Keeps choices in the game's own preferences domain, as nxnative expects, and shows whether a value comes from a launch override, `env.txt`, the bundle, a saved choice, or the tested default.
- Headless prewarm sync with `nxnative --update-prewarm`, plus import/export of `pso_user.tsv` through `~/Games/Prewarm`.

### Mods, cheats, players and saves

- Atmosphère cheat files from flat or SD-card layouts, per-cheat toggles, master disable, metadata sections, and a safe-mode warning.
- RomFS mods through the `DM_ROMFS_OVERLAY` line, with stable winning order and `00_` shared folders kept first.
- Player profiles that hand nxnative a separate `DM_SAVE` tree, preserving `_device`, `_userN`, `.users`, and cloud-sync siblings.
- Timestamped save snapshots before a start with mods or cheats, keeping the last five.

### Captures and diagnostics

- Capture button: short press saves a PNG screenshot, long press exports the last 30-second rolling clip.
- Media gallery with a controller-driven image and video viewer.
- Non-zero exit detection, `log.txt` / `log.prev.txt` / `.ips` collection, a crash modal, and a GitHub-ready zip bundle capped under 20 MB with `env.txt`, logs, events, DMCommit/DMChain metadata and system information.

## Controls

| Controller | Keyboard | Action |
|---|---|---|
| D-pad / left stick | Arrow keys | Move focus |
| A | Return / Space | Choose / play |
| B | Esc | Back / close |
| X | X | Secondary action |
| Y | Y | Tertiary action |
| LB / RB | `[` / `]` | Previous / next section |
| Menu | Tab | Menu action |
| Options | O | Audio output on the library screen |
| Capture / Share | C / V | Screenshot / rolling clip |
| Select + Start | — | Exit a running game |
| Home (2 s) | — | Exit a running game |

Every screen, list, drawer, chooser, and confirmation is reachable with the D-pad and A/B. Mouse and keyboard work in parallel.

## Where things live

| Path | What |
|---|---|
| `~/Library/Application Support/nxshell/` | settings, build work folders, metadata, media, snapshots, diagnostics |
| `~/Library/Application Support/nxnative/<title ID>/` | the game's `env.txt`, `mods/`, `cheats/`, `profiles/`, and save tree |
| `~/Library/Logs/nxshell/` | launcher session logs |
| `~/Library/Logs/nxnative/<title ID>.log` | the game's own log |
| `~/Pictures/nxnative/<title ID>/` | screenshots the game saves itself |

## Architecture

```
Sources/NXShellCore/          testable managers and models
  BuildManager.swift          FIFO queue, preflight, process group, JSON progress
  GameConfigManager.swift     launcher.json, env.txt, saved choices, launch, prewarm
  CheatStore.swift            Atmosphère cheat files and toggles
  ModStore.swift              RomFS overlay ordering
  SaveProfileStore.swift      DM_SAVE profiles and rolling snapshots
  ControllerHub.swift         GameController input, HUD, chords, haptics
  CaptureManager.swift        ScreenCaptureKit screenshots and rolling clips
  AudioManager.swift          Core Audio output devices
  DisplayManager.swift        Core Graphics display modes
  LibraryStore.swift          game scanning and import
  MetadataService.swift       TitleDB cache and artwork
  DiagnosticsService.swift    crash reports and issue bundles
Sources/nxshell/              SwiftUI console shell
```

## Privacy

nxshell sends no telemetry. Metadata is fetched from the public TitleDB list (and artwork URLs it names) only when online metadata is on. Issue bundles are written locally and never uploaded.

## License

MIT. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
