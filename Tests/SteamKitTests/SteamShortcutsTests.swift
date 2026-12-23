import Foundation
import Testing
@testable import SteamKit

struct SteamShortcutsTests {
    @Test func readsBinaryShortcutsAndComputesRunLinks() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.signIn()
        let day = Date(timeIntervalSince1970: 1_764_000_000)
        let shortcuts = [
            SteamShortcut(
                appID: 0x8000_0042,
                name: "Celeste Modded",
                exe: "\"/Applications/Celeste.app\"",
                startDir: "/Applications",
                icon: "/Applications/Celeste.app/Contents/Resources/icon.icns",
                shortcutPath: "/Users/player/Desktop/Celeste.lnk",
                launchOptions: "--fullscreen",
                isHidden: false,
                allowDesktopConfig: true,
                allowOverlay: true,
                openVR: false,
                lastPlayed: day,
                tags: ["Favorites", "Platformer"]
            ),
            SteamShortcut(
                appID: 0x8000_0099,
                name: "Hidden App",
                exe: "/usr/local/bin/tool",
                isHidden: true,
                allowDesktopConfig: false,
                allowOverlay: false,
                openVR: true
            ),
        ]
        try fake.fixture.setShortcuts(shortcuts)

        let readBack = fake.steam.shortcuts()
        #expect(readBack == shortcuts)
        #expect(readBack[0].gameID == ((UInt64(0x8000_0042) << 32) | 0x0200_0000))
        #expect(readBack[0].runURL == SteamLink.run(appID: String((UInt64(0x8000_0042) << 32) | 0x0200_0000)))

        let accountID = try #require(SteamUser(id: "76561198000000001").accountID)
        #expect(fake.steam.shortcuts(accountID: accountID).count == 2)
    }

    @Test func survivesEmptyAndTruncatedShortcutsFiles() {
        #expect(SteamShortcuts.parse(Data()).isEmpty)
        let firstOnly = SteamFixture.encodeShortcuts([
            SteamShortcut(appID: 1, name: "First", exe: "/first"),
        ])
        let twoShortcuts = SteamFixture.encodeShortcuts([
            SteamShortcut(appID: 1, name: "First", exe: "/first"),
            SteamShortcut(appID: 2, name: "Second", exe: "/second"),
        ])
        // Truncate right inside the second shortcut's header before AppName/Exe: first shortcut survives cleanly.
        let truncated = twoShortcuts.prefix(firstOnly.count + 4)
        let parsed = SteamShortcuts.parse(Data(truncated))
        #expect(parsed.count == 1)
        #expect(parsed.first?.name == "First")
    }

    @Test func skipsUnknownFieldTypesAndHandlesNonUTF8Strings() {
        var data = Data()
        data.append(0x00)
        data.append(contentsOf: "shortcuts\0".utf8)
        data.append(0x00)
        data.append(contentsOf: "0\0".utf8)
        // Float32 (0x03) + 4 bytes
        data.append(0x03)
        data.append(contentsOf: "score\0".utf8)
        data.append(contentsOf: [0, 0, 0x80, 0x3F])
        // Int64 (0x07) + 8 bytes
        data.append(0x07)
        data.append(contentsOf: "big\0".utf8)
        data.append(contentsOf: [1, 2, 3, 4, 5, 6, 7, 8])
        // AppName with invalid UTF-8 byte
        data.append(0x01)
        data.append(contentsOf: "AppName\0".utf8)
        data.append(contentsOf: "Caf".utf8)
        data.append(0xE9)
        data.append(0x00)
        data.append(0x01)
        data.append(contentsOf: "Exe\0/bin/app\0".utf8)
        data.append(0x08)
        data.append(0x08)
        data.append(0x08)

        let parsed = SteamShortcuts.parse(data)
        #expect(parsed.count == 1)
        #expect(parsed[0].name == "Caf\u{FFFD}")
        #expect(parsed[0].exe == "/bin/app")
    }
}
