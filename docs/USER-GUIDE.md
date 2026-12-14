# nxshell user guide

nxshell is a controller-first macOS front end for games you built with
[nxnative](https://github.com/seedds/nxnative). It keeps a game library, queues builds, manages
each game's settings, mods, cheats, players and saves, and collects captures and crash reports.

## Requirements

- An Apple silicon Mac running macOS 26.6 or later.
- Xcode 27.2 or the matching command line tools, with the Metal toolchain installed.
- An nxnative checkout containing `scripts/build_ipa_from_nsp.py`.
- Games built as macOS apps with nxnative, usually in `~/Applications/nxnative`.

nxshell never bundles game files, firmware, encryption keys, shaders or artwork.

## First run

1. Open **Settings**.
2. Set the game library, the nxnative checkout and, if you use it, the NUP watch folder.
3. Leave **Auto-prepare builds** on if you want nxshell to pull nxnative and prepare its
   Python tools automatically.
4. Allow the macOS prompts nxshell needs:
   - Bluetooth, for wireless controllers.
   - Screen Recording, for screenshots and clips.
   - Input Monitoring, if a controller or keyboard is not seen.
   - Microphone or Local Network only when a game asks for them.
5. Put games in the library. nxshell reads any `.app` with an nxnative executable or an
   `org.nxnative.*` bundle ID.

## Controls

| Controller | Keyboard | Action |
|---|---|---|
| D-pad / left stick | Arrow keys | Move focus |
| A | Return / Space | Choose, play |
| B | Esc | Back, close |
| X | X | Secondary action |
| Y | Y | Tertiary action |
| LB / RB | `[` / `]` | Previous / next section |
| Menu | Tab | Menu action |
| Options | O | Audio, or Setup on the Builds screen |
| Capture / Share | C / V | Screenshot / rolling clip |
| Select + Start | — | Exit a running game |
| Home (2 s) | — | Exit a running game |

Every screen, list, drawer, chooser and confirmation can be reached with the D-pad and A/B.
Mouse and keyboard work in parallel.

## Library

The Library is a fullscreen, Switch-style horizontal game rail. Fullscreen fills the
selected display directly rather than opening a separate macOS full-screen Space; turn it off
in Settings if you want a window.

- Left and right (or up and down) move through the library.
- A starts the selected game.
- X opens the game's details.
- Y changes the sort order.
- LB and RB switch between Library, Builds, Media and Settings.

The selected game's cover is used as the backdrop. Metadata comes from the app itself, or from
TitleDB when online metadata is on. You can override artwork by putting files in
`~/Library/Application Support/nxshell/metadata/<title ID>/`.

## Builds

Use **Add** in the Builds screen to choose a `.nup` file or a dump folder. Drag and drop and
**Scan NUPs** also work. Builds run one at a time in the order they were added.

### Dump folder layout

A dump folder is the game folder, not one of its inner folders:

```text
Mario Kart World/
  base/                         optional when an update holds the whole game
    exefs/
    romfs/
  updates/
    917504/                     the title version as a decimal number
      exefs/
      romfs/
  dlc/                          optional
    <DLC title ID>/
      1/
        romfs/
```

An update-only dump is valid:

```text
Mario Kart World/
  updates/
    917504/
      exefs/
      romfs/
```

A folder that holds one version directly also works:

```text
Mario Kart World/
  exefs/
  romfs/
```

Do not add the `updates` folder itself. Choose `Mario Kart World`, or choose
`updates/917504` if you intentionally want that one version without its version label.

### Build environment

nxshell prepares the Python environment for nxnative:

- It pulls the nxnative checkout with `git pull --ff-only`.
- It creates a Python 3.12+ virtual environment in
  `~/Library/Application Support/nxshell/venv`.
- It installs nxnative's `.github/requirements/tools.txt`.
- It runs builds with that Python and checks for `zstd`, `make`, `glslangValidator`, Xcode
  and the Metal toolchain.

Run it manually with the **Setup** button in Builds, the Options button there, or the
**Update nxnative and tools** row in Settings.

### Queue controls

- A opens the selected build's log.
- Menu opens the Add browser.
- Options runs Setup.
- Y scans the NUP watch folder.
- X cancels the selected build.
- Finished jobs can be cleared.

The log keeps the nxnative JSON progress, stderr and the per-game work logs. Cancel sends a
termination signal to the whole build process group. When a build finishes, the app is imported
and its TitleDB metadata is fetched and cached automatically, so the library card gets its name,
banner and cover without another step.

## Game details

Open a game with X. The tabs are:

- **Overview**: play, close a running game, open settings or mods and cheats, sync the shader
  prewarm list, and read title metadata.
- **Settings**: every row from the game's own `launcher.json`, with its tested default and
  where the current value comes from. Left and right change a value.
- **Cheats**: Atmosphère cheat files, per-cheat switches, the master switch and the
  safe-mode warning.
- **Mods**: RomFS mods, kept in a stable priority order.
- **Players**: local player profiles, each with its own `DM_SAVE`.
- **Saves**: manual snapshots and the last five rolling snapshots.
- **Tools**: prewarm sync, prewarm import/export, nxnative update, build cache cleanup and
  links to the game's files.

Settings are stored in the game's own preferences domain. `env.txt` values stay fixed and take
precedence.

## Media

The Media tab lists screenshots and clips.

- Capture button: a short press saves a PNG, a long press saves the last 30 seconds as a clip.
- A opens the selected item.
- X deletes it after confirmation.
- In the viewer, B closes, A plays or pauses a clip, and left/right seek 10 seconds.

## Crash reports

When a game exits with a failure, nxshell reads its log and any matching macOS `.ips` report.
The crash screen can export a zip bundle for an issue. Nothing is uploaded.

## Where things live

| Path | Contents |
|---|---|
| `~/Library/Application Support/nxshell/` | Settings, build work, metadata, media, snapshots, sessions and diagnostics |
| `~/Library/Application Support/nxshell/venv/` | Prepared Python environment |
| `~/Library/Application Support/nxnative/<title ID>/` | `env.txt`, `mods/`, `cheats/`, profiles and saves |
| `~/Library/Logs/nxshell/` | Launcher session logs |
| `~/Library/Logs/nxnative/<title ID>.log` | The game's own log |
| `~/Pictures/nxnative/<title ID>/` | Screenshots saved by the game |

## Troubleshooting

- **`prod.keys (-k) not given`**: the chosen folder was not recognized as a dump. Choose the
  game folder that holds `base/` or `updates/`, or a `.nup` file. Dumps and NUP files need no
  keys. NSP folders need nxnative's `prod.keys` handling, which nxshell does not pass.
- **Metal toolchain missing**: install it from Xcode Settings > Components, or run
  `xcodebuild -downloadComponent MetalToolchain`.
- **A controller is not seen**: allow nxshell in System Settings > Privacy & Security >
  Input Monitoring, then restart it.
- **Captures are black or fail**: allow Screen Recording for nxshell.
- **The app icon in Finder is stale**: macOS caches icons by path. Reboot, or clear the icon
  cache with `sudo rm -rf /Library/Caches/com.apple.iconservices.store` and restart Finder.
- **Setup fails**: check the nxnative path, network access, and that `brew install zstd glslang`
  has been run if those tools are missing.
