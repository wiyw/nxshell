# Developing nxshell

## Toolchain

- Apple silicon Mac, macOS 26.6+
- Xcode 27.2 (Swift 6.4 toolchain, macOS 26 SDK)
- Metal toolchain installed in Xcode
- Python 3.12+ for nxnative's build script
- nxnative checkout with `scripts/build_ipa_from_nsp.py`

The package uses `swift-tools-version: 6.2` and Swift 5 language mode.

## Build and test

```sh
swift build                 # debug executable
swift test                  # NXShellCore tests
make verify                 # release build with -warnings-as-errors, then tests
make app                    # dist/nxshell.app
make run                    # build and open the app
make install                # copy to /Applications
make clean
```

`make app` generates the `.icns` from `Resources/nxshell.svg`, copies `Info.plist`, the notices
and the README into the app, and signs it with `Resources/nxshell.entitlements`.

The icon is generated and ignored by git. When the icon changes, bump `CFBundleVersion` in
`Resources/Info.plist`; macOS caches app icons by path and version.

## Repository layout

```text
Package.swift
Makefile
Resources/           Info.plist, entitlements, icon source
Sources/NXShellCore/ managers and models
Sources/nxshell/     SwiftUI app
Tests/NXShellCoreTests/
docs/
```

`_refs/` holds upstream reference checkouts for local reading. It is ignored and must not be
shipped. `nups`, `.build/`, `dist/` and generated icons are ignored too.

## Conventions

- Managers and models belong in `NXShellCore`; SwiftUI and app coordination belong in
  `nxshell`.
- Managers are `@MainActor` when they touch UI, AppKit or user defaults. Long work is async.
- Long-running subprocesses go through `ChildProcess`, never a raw `Process` that cannot be
  cancelled as a group.
- Preserve user data. Write atomically and move replaced files to the Trash when a person might
  want them back.
- No force unwraps, `try!` or empty catches in new code.
- Log or surface errors. Do not silently drop a failure.
- Keep nxnative paths and command-line contracts in one place, and document any new switch in
  the user guide.
- Do not copy GPL nxLaunch source. It is a behavioural reference only.
- Do not bundle game files, firmware, keys, shaders or artwork.

## Testing

Tests use Swift Testing:

```swift
@Suite("Name")
struct NameTests {
    @Test("what it checks")
    func caseName() { #expect(value == expected) }
}
```

The current suite covers environment files, `launcher.json`, build progress, build inputs,
settings decoding, child processes and cheat build IDs. Add a test for every pure parsing or
file-format rule you add. UI behaviour is checked by running the app.

## Adding a manager

1. Put the type in `Sources/NXShellCore`.
2. Persist under `AppPaths` with a small Codable model and atomic writes.
3. Expose user-visible state with `@Published` if a view observes it.
4. Instantiate it in `AppModel` and inject it into the environment in `NXShellApp`.
5. Add focused tests for the parts that do not need a window.
6. Document the user-facing behaviour in `docs/USER-GUIDE.md`.

## Adding a screen

1. Keep focus state in the view and read `controller.inputs` only while
   `controller.isTopScreen(id)`.
2. Push and pop the screen id on appear and disappear.
3. Handle D-pad, A and B. Add mouse taps and keyboard through the shared input mapping.
4. Reuse `ActionRow`, `ConsoleButton`, `HintChip` and the theme tokens.
5. Keep every visual state: loading, empty, error and focused.

## Environment setup code

`BuildManager.prepareEnvironment` does the same work as nxnative's documented setup:

- `git pull --ff-only` in the nxnative checkout
- a venv at `~/Library/Application Support/nxshell/venv`
- `pip install -r nxnative/.github/requirements/tools.txt`
- a marker file so unchanged requirements are not installed twice

It prefers Python 3.14, then 3.13, 3.12, then any Python 3.12+ on PATH. Builds run with the venv
Python. Homebrew tools (`zstd`, `glslangValidator`) are checked, not installed.

## Packaging and release

```sh
make verify
make app
```

The app is ad-hoc signed. `Info.plist` declares macOS 26.6, the Bluetooth, microphone and local
network strings, and the game controller profiles. The entitlements file disables App Sandbox.

Before a release, update:

- `CFBundleShortVersionString` and `CFBundleVersion`
- `README.md` and `docs/`
- `THIRD_PARTY_NOTICES.md` if a reference or licence changed

## Licensing

nxshell is MIT. Upstream MIT notices stay in `THIRD_PARTY_NOTICES.md`. The Unslop design
guidance is CC BY 4.0 and keeps its attribution there. nxLaunch is GPL-3.0 and must not be copied
into this MIT project.
