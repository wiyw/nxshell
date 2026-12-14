import Foundation
import Testing
@testable import NXShellCore

@Suite("Environment files")
struct EnvFileTests {
    @Test("keeps comments and unrelated lines while setting a key")
    func setPreservesOtherLines() {
        var env = EnvFile(text: "# player settings\nDM_FPS_TARGET=60\nDM_NETWORK=lan\n")
        env.set("DM_FPS_TARGET", "30")
        #expect(env.value(for: "DM_FPS_TARGET") == "30")
        #expect(env.value(for: "DM_NETWORK") == "lan")
        #expect(env.text.contains("# player settings"))
    }

    @Test("removes every duplicate of a key")
    func removesDuplicates() {
        var env = EnvFile(text: "DM_A=1\nDM_B=2\nDM_A=3\n")
        env.set("DM_A", nil)
        #expect(env.value(for: "DM_A") == nil)
        #expect(env.value(for: "DM_B") == "2")
        #expect(env.text == "DM_B=2\n")
    }

    @Test("last value wins when reading")
    func lastValueWins() {
        let env = EnvFile(text: "DM_A=1\nDM_A=2\n")
        #expect(env.value(for: "DM_A") == "2")
    }
}

@Suite("launcher.json")
struct LauncherSettingsTests {
    @Test("reads schema 1 rows")
    func parsesRows() throws {
        let json = """
        {"schema":1,"game":"01007EF00011E000","settings":[
          {"env":"DM_FPS_TARGET","kind":"choice","section":"Game","label":"Frame rate","note":"","default":"60","options":[["30","30 fps"],["60","60 fps"]]},
          {"env":"DM_RENDER_SCALE","kind":"range","section":"Game","label":"Render scale","note":"","default":"1.0","min":0.5,"max":1.0,"step":0.05},
          {"env":"DM_RUMBLE","kind":"toggle","section":"Controls","label":"Rumble","note":"","default":"on","on":"on","off":"off"}
        ]}
        """
        let settings = try #require(LauncherSettings.parse(Data(json.utf8)))
        #expect(settings.titleID == "01007EF00011E000")
        #expect(settings.settings.count == 3)
        let fps = try #require(settings["DM_FPS_TARGET"])
        #expect(fps.values == ["30", "60"])
        #expect(fps.title(for: "30") == "30 fps")
        let scale = try #require(settings["DM_RENDER_SCALE"])
        #expect(scale.accepts("0.75"))
        #expect(!scale.accepts("1.5"))
        #expect(Double(scale.nextValue(after: "1.0", direction: 1)) == 0.5)
    }

    @Test("skips malformed rows and keeps sections in order")
    func skipsMalformed() throws {
        let json = """
        {"settings":[
          {"env":"BAD","kind":"choice","label":"Bad","default":"x"},
          {"env":"DM_A","kind":"toggle","section":"Game","label":"A","default":"on","on":"on","off":"off"},
          {"env":"DM_B","kind":"toggle","section":"Controls","label":"B","default":"off","on":"on","off":"off"}
        ]}
        """
        let settings = try #require(LauncherSettings.parse(Data(json.utf8)))
        #expect(settings.settings.map(\.env) == ["DM_A", "DM_B"])
        #expect(settings.sections == ["Game", "Controls"])
    }
}

@Suite("Build progress")
struct BuildOutputReaderTests {
    @Test("turns JSON events into progress, game info and an error")
    func readsEvents() {
        var reader = BuildOutputReader()
        _ = reader.read(#"{"ev": "stage", "t": 1700000000, "k": 1, "n": 2, "name": "Extract"}"#)
        #expect(reader.progress?.stage == 1)
        #expect(reader.progress?.stages == 2)
        #expect(reader.sawStage)

        _ = reader.read(#"{"ev": "progress", "t": 1700000001, "k": 1, "frac": 0.5, "done": 5, "total": 10, "unit": "files", "eta": 3}"#)
        #expect(reader.progress?.stageFraction == 0.5)
        #expect(reader.progress?.count == "5/10 files")
        #expect(abs((reader.progress?.fraction ?? 0) - 0.25) < 0.0001)

        _ = reader.read(#"{"ev": "stage_end", "t": 1700000002, "k": 1, "name": "Extract", "ok": true, "elapsed": 12}"#)
        #expect(reader.progress?.finished == true)

        _ = reader.read(#"{"ev": "game", "title_id": "01007EF00011E000", "name": "Test Game", "version": "1.0", "bundle_id": "org.nxnative.01007ef00011e000", "out": "/tmp/Test Game.app"}"#)
        #expect(reader.game.titleID == "01007EF00011E000")
        #expect(reader.game.name == "Test Game")
        #expect(reader.game.output == "/tmp/Test Game.app")

        _ = reader.read(#"{"ev": "say", "msg": "[RED] the build stopped"}"#)
        #expect(reader.lastErrorMessage == "the build stopped")
    }

    @Test("keeps ordinary lines")
    func ordinaryLine() {
        var reader = BuildOutputReader()
        let lines = reader.read("not json")
        #expect(lines == ["not json"])
        #expect(reader.progress == nil)
    }
}

@Suite("Build inputs")
struct BuildInputTests {
    @Test("finds a title ID in a file name")
    func titleIDFromName() {
        let url = URL(fileURLWithPath: "/tmp/My Game (01007EF00011E000).nup")
        #expect(BuildManager.titleIDHint(for: url) == "01007EF00011E000")
    }

    @Test("falls back to a safe folder name")
    func fallbackName() {
        let url = URL(fileURLWithPath: "/tmp/Some Dump!")
        let hint = BuildManager.titleIDHint(for: url)
        #expect(!hint.isEmpty)
        #expect(!hint.contains(" "))
    }
}

@Suite("Settings")
struct ShellSettingsTests {
    @Test("a partial file keeps the defaults")
    func partialDecode() throws {
        let data = Data(#"{"libraryDirectory":"/Games","theme":"ocean"}"#.utf8)
        let settings = try JSONDecoder().decode(ShellSettings.self, from: data)
        #expect(settings.libraryDirectory == "/Games")
        #expect(settings.theme == .ocean)
        #expect(settings.nxnativePath == ShellSettings().nxnativePath)
        #expect(settings.soundsEnabled)
    }

    @Test("the per-game button choice falls back to the global one")
    func buttonSwap() {
        var settings = ShellSettings(swapFaceButtons: true)
        #expect(settings.buttonSwap(for: "0100000000000000"))
        settings.perGameButtonSwap["0100000000000000"] = false
        #expect(!settings.buttonSwap(for: "0100000000000000"))
    }
}

@Suite("Child processes")
struct ChildProcessTests {
    @Test("runs a command and collects stdout")
    func runsEcho() async throws {
        let result = try await ChildProcess.run(
            executable: URL(fileURLWithPath: "/bin/echo"),
            arguments: ["hello", "nxshell"]
        )
        #expect(result.exit.succeeded)
        #expect(result.stdout == "hello nxshell")
    }

    @Test("reports a non-zero exit")
    func reportsFailure() async throws {
        let result = try await ChildProcess.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exit 7"]
        )
        #expect(result.exit.code == 7)
        #expect(!result.exit.succeeded)
    }
}

@Suite("Cheat files")
struct CheatStoreTests {
    @Test("reads a build ID from a cheat file name")
    func buildID() {
        #expect(CheatStore.buildID(from: URL(fileURLWithPath: "/tmp/0123456789ABCDEF.txt")) == "0123456789ABCDEF")
        #expect(CheatStore.buildID(from: URL(fileURLWithPath: "/tmp/readme.txt")) == nil)
        #expect(CheatStore.buildID(from: URL(fileURLWithPath: "/tmp/0123456789ABCDEF0123.txt")) == "0123456789ABCDEF")
    }
}
