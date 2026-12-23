import Foundation
import Testing
@testable import SteamKit

/// A fake Steam folder and a second library on a drive.
struct FakeSteam {
    let scratch: Scratch
    let fixture: SteamFixture
    var steam: Steam { fixture.steam }
    var root: URL { fixture.root }
    var drive: URL { scratch.url("Drive/SteamLibrary") }

    init(_ name: String = #function) throws {
        scratch = try Scratch(name)
        fixture = try SteamFixture(root: scratch.url("Steam"))
    }
}

struct SteamLibraryTests {
    @Test func defaultRootIsInApplicationSupport() {
        let home = URL(fileURLWithPath: "/Users/someone")
        #expect(Steam.defaultRoot(home: home).path == "/Users/someone/Library/Application Support/Steam")
        #expect(Steam.defaultRoot.path.hasSuffix("/Library/Application Support/Steam"))
    }

    @Test func listsEveryLibraryOnceAndKeepsUnpluggedOnes() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.addLibrary(fake.drive, label: "Games")
        try fake.fixture.addLibrary(URL(fileURLWithPath: "/Volumes/SteamKitAbsentDrive/SteamLibrary"), connected: false)
        try fake.fixture.addLibrary(fake.root) // listed twice
        try fake.fixture.install(appID: "413150", name: "Stardew Valley", in: fake.drive)
        let libraries = fake.steam.libraries()
        #expect(libraries.map(\.folder.lastPathComponent) == ["Steam", "SteamLibrary", "SteamLibrary"])
        #expect(libraries.map(\.isReachable) == [true, true, false])
        #expect(libraries[1].label == "Games")
        #expect(libraries[1].apps == ["413150": 1_000])
    }

    @Test func steamsOwnFolderComesFirstWhenTheFileLeavesItOut() throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        try scratch.folder("Steam/steamapps")
        try scratch.folder("Drive/steamapps")
        try scratch.write("Steam/steamapps/libraryfolders.vdf", """
        "libraryfolders" { "1" { "path" "\(scratch.url("Drive").path)" } }
        """)
        #expect(Steam(root: scratch.url("Steam")).libraries().map(\.folder.lastPathComponent) == ["Steam", "Drive"])
    }

    @Test func readsTheOldLibraryFoldersFormat() throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        try scratch.folder("Steam/steamapps")
        try scratch.write("Steam/steamapps/libraryfolders.vdf", """
        "LibraryFolders"
        {
        \t"TimeNextStatsReport"\t\t"1234"
        \t"ContentStatsID"\t\t"-1"
        \t"1"\t\t"\(scratch.url("Old").path)"
        }
        """)
        #expect(Steam(root: scratch.url("Steam")).libraries().map(\.folder.lastPathComponent) == ["Steam", "Old"])
    }

    @Test func withoutLibraryFoldersSteamsOwnFolderIfItHasOne() throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let steam = Steam(root: scratch.url("Steam"))
        #expect(steam.libraries().isEmpty)
        #expect(!steam.isInstalled)
        try scratch.folder("Steam/steamapps")
        #expect(steam.libraries().map(\.folder) == [scratch.url("Steam")])
        #expect(steam.isInstalled)
    }

    @Test func mapsWindowsPathsWithTheAppsRule() throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let bottle = scratch.url("Bottle")
        try scratch.folder("Bottle/drive_c/Steam/steamapps")
        try scratch.folder("Bottle/drive_c/Games/steamapps")
        try scratch.write("Bottle/drive_c/Steam/steamapps/libraryfolders.vdf", #"""
        "libraryfolders" { "0" { "path" "C:\\Steam" } "1" { "path" "C:\\Games" } "2" { "path" "Q:\\Nope" } }
        """#)
        let steam = Steam(root: bottle.appending(path: "drive_c/Steam")) { path in
            guard path.hasPrefix(#"C:\"#) else { return nil }
            return bottle.appending(path: "drive_c/" + path.dropFirst(3).replacingOccurrences(of: #"\"#, with: "/"))
        }
        #expect(steam.libraries().map(\.folder.lastPathComponent) == ["Steam", "Games"])
    }

    @Test func deduplicatesSymlinkedAndCaseDifferentLibrariesAndPreservesLabel() throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        try scratch.folder("Steam/steamapps")
        try scratch.folder("Drive/SteamLibrary/steamapps")
        try FileManager.default.createSymbolicLink(
            at: scratch.url("DriveLink"),
            withDestinationURL: scratch.url("Drive/SteamLibrary")
        )
        let drivePath = scratch.url("Drive/SteamLibrary").path(percentEncoded: false)
        let linkPath = scratch.url("DriveLink").path(percentEncoded: false)
        let upperPath = drivePath.replacingOccurrences(of: "SteamLibrary", with: "STEAMLIBRARY")
        try scratch.write("Steam/steamapps/libraryfolders.vdf", """
        "libraryfolders"
        {
            "1" { "path" "\(linkPath)" "label" "" "apps" { "413150" "100" } }
            "2" { "path" "\(upperPath)" "label" "External" "apps" { "367520" "200" } }
        }
        """)
        let libraries = Steam(root: scratch.url("Steam")).libraries()
        #expect(libraries.count == 2)
        #expect(libraries[1].label == "External")
        #expect(libraries[1].apps == ["413150": 100, "367520": 200])
    }
}

struct SteamAppTests {
    @Test func readsAManifest() throws {
        let library = URL(fileURLWithPath: "/L")
        let app = try #require(SteamApp(manifest: """
        "AppState"
        {
        \t"appid"\t\t"1086940"
        \t"name"\t\t"Baldur's Gate 3"
        \t"StateFlags"\t\t"4"
        \t"installdir"\t\t"Baldurs Gate 3"
        \t"LastUpdated"\t\t"1764000000"
        \t"LastPlayed"\t\t"0"
        \t"SizeOnDisk"\t\t"152438221313"
        \t"buildid"\t\t"20516337"
        \t"TargetBuildID"\t\t"0"
        \t"InstalledDepots" { "1419657" { "manifest" "123" "size" "456" } }
        }
        """, library: library))
        #expect(app.id == "1086940")
        #expect(app.name == "Baldur's Gate 3")
        #expect(app.installDir == "Baldurs Gate 3")
        #expect(app.sizeOnDisk == 152_438_221_313)
        #expect(app.lastUpdated == Date(timeIntervalSince1970: 1_764_000_000))
        #expect(app.lastPlayed == nil)
        #expect(app.isFullyInstalled && !app.isUpdatePending && !app.isSteamTool)
        #expect(app.folder.path == "/L/steamapps/common/Baldurs Gate 3")
        #expect(app.manifestFile.path == "/L/steamapps/appmanifest_1086940.acf")
        #expect(app.manifest["AppState"]?["InstalledDepots"]?["1419657"]?["size"]?.string == "456")
        #expect(app.runURL.absoluteString == "steam://rungameid/1086940")
    }

    @Test func needsAnIDAndAFolderAndFallsBackToTheFolderName() {
        let library = URL(fileURLWithPath: "/L")
        #expect(SteamApp(manifest: #""AppState" { "appid" "1" }"#, library: library) == nil)
        #expect(SteamApp(manifest: #""AppState" { "installdir" "X" }"#, library: library) == nil)
        #expect(SteamApp(manifest: "junk", library: library) == nil)
        let app = SteamApp(manifest: #""AppState" { "appid" "1" "installdir" "Folder" }"#, library: library)
        #expect(app?.name == "Folder")
        // No StateFlags: counted as installed.
        #expect(app?.isFullyInstalled == true)
    }

    @Test func statesAndUpdates() {
        func app(_ flags: Int, build: String = "1", target: String = "1") -> SteamApp {
            SteamApp(id: "1", name: "A", installDir: "A", stateFlags: flags, buildID: build, targetBuildID: target, library: URL(fileURLWithPath: "/"))
        }
        #expect(app(4).isFullyInstalled)
        #expect(!app(1026).isFullyInstalled) // still downloading
        #expect(app(6).isFullyInstalled && app(6).isUpdatePending) // installed, update queued
        #expect(app(4, build: "1", target: "2").isUpdatePending)
        #expect(!app(4, build: "1", target: "0").isUpdatePending)
        #expect(!app(4, build: "1", target: "").isUpdatePending)
    }

    @Test func knowsSteamsOwnTools() {
        func app(_ id: String, _ name: String) -> SteamApp { SteamApp(id: id, name: name, installDir: name, library: URL(fileURLWithPath: "/")) }
        #expect(app("228980", "Steamworks Common Redistributables").isSteamTool)
        #expect(app("2805730", "Custom Name").isSteamTool) // Proton 9.0
        #expect(app("2348590", "Custom Name").isSteamTool) // Proton 8.0
        #expect(app("1493710", "Custom Name").isSteamTool) // Proton Experimental
        #expect(app("250820", "Custom Name").isSteamTool)  // SteamVR
        #expect(app("1628350", "Steam Linux Runtime 3.0 (sniper)").isSteamTool)
        #expect(app("1", "Proton 9.0").isSteamTool)
        #expect(!app("367520", "Hollow Knight").isSteamTool)
    }

    @Test func rejectsPathTraversalAndNonASCIIDigitsInAppID() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        let library = URL(fileURLWithPath: "/L")
        #expect(SteamApp(manifest: #""AppState" { "appid" "../evil" "installdir" "X" }"#, library: library) == nil)
        #expect(SteamApp(manifest: #""AppState" { "appid" "a/b" "installdir" "X" }"#, library: library) == nil)
        #expect(SteamApp(manifest: #""AppState" { "appid" "a\\b" "installdir" "X" }"#, library: library) == nil)
        #expect(SteamApp(manifest: #""AppState" { "appid" "٣٦٧٥٢٠" "installdir" "X" }"#, library: library) == nil)
        #expect(fake.steam.app(id: "../etc/passwd") == nil)
        #expect(fake.steam.app(id: "413150/..") == nil)
        #expect(fake.steam.app(id: "413150\\bad") == nil)
        #expect(fake.steam.app(id: "٣٦٧٥٢٠") == nil)
        #expect(fake.steam.app(id: "") == nil)
    }
}

struct InstalledGamesTests {
    @Test func gamesAreFullyInstalledAndNotTools() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.install(appID: "367520", name: "Hollow Knight")
        try fake.fixture.install(appID: "228980", name: "Steamworks Common Redistributables", installDir: "Steamworks Shared", macApp: false)
        try fake.fixture.install(appID: "1086940", name: "Baldur's Gate 3", installDir: "Baldurs Gate 3", stateFlags: 1026)
        try fake.fixture.install(appID: "1569580", name: "Blue Prince", stateFlags: 6)
        #expect(fake.steam.apps().map(\.id) == ["1086940", "1569580", "367520", "228980"])
        #expect(fake.steam.games().map(\.id) == ["1569580", "367520"])
    }

    @Test func findsGamesInEveryConnectedLibraryOnce() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.addLibrary(fake.drive)
        try fake.fixture.install(appID: "413150", name: "Stardew Valley", in: fake.drive)
        try fake.fixture.install(appID: "367520", name: "Hollow Knight")
        // A stale copy of the same manifest on the drive.
        try fake.fixture.install(appID: "367520", name: "Hollow Knight", in: fake.drive)
        let games = fake.steam.games()
        #expect(games.map(\.id) == ["367520", "413150"])
        #expect(games[0].library == fake.root)
        #expect(games[1].library.standardizedFileURL == fake.drive.standardizedFileURL)
    }

    @Test func installingIntoALibraryThatWasntAddedListsIt() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.install(appID: "413150", name: "Stardew Valley", sizeOnDisk: 42, in: fake.drive)
        let libraries = fake.steam.libraries()
        #expect(libraries.map(\.folder.standardizedFileURL) == [fake.root.standardizedFileURL, fake.drive.standardizedFileURL])
        #expect(libraries.last?.apps == ["413150": 42])
        #expect(fake.steam.games().map(\.id) == ["413150"])
        // Installing again into it doesn't list it twice.
        try fake.fixture.install(appID: "367520", name: "Hollow Knight", in: fake.drive)
        #expect(fake.steam.libraries().count == 2)
        #expect(fake.steam.libraries().last?.apps.keys.sorted() == ["367520", "413150"])
    }

    @Test func findsAnAppAndItsFolder() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.addLibrary(fake.drive)
        let folder = try fake.fixture.install(appID: "413150", name: "Stardew Valley", in: fake.drive)
        #expect(fake.steam.app(id: "413150")?.name == "Stardew Valley")
        #expect(fake.steam.app(id: "1") == nil)
        #expect(fake.steam.app(installDir: "stardew valley")?.id == "413150")
        #expect(fake.steam.installFolder(appID: "413150") == folder)
        #expect(fake.steam.installFolder(named: "Stardew Valley") == folder)
        #expect(fake.steam.installFolder(named: "Nothing") == nil)
        // The folder gone, the manifest left: no folder.
        try FileManager.default.removeItem(at: folder)
        #expect(fake.steam.installFolder(appID: "413150") == nil)
    }

    @Test func lookupsTakeTheFirstConnectedLibrary() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.addLibrary(fake.drive)
        try fake.fixture.addLibrary(fake.scratch.url("Gone/SteamLibrary"), connected: false)
        let first = try fake.fixture.install(appID: "367520", name: "Hollow Knight", buildID: "1")
        try fake.fixture.install(appID: "367520", name: "Hollow Knight", buildID: "2", in: fake.drive)
        let stardew = try fake.fixture.install(appID: "413150", name: "Stardew Valley", in: fake.drive)
        try fake.fixture.install(appID: "1086940", name: "Baldur's Gate 3", installDir: "Baldurs Gate 3", stateFlags: 1026)
        let steam = fake.steam
        #expect(steam.app(id: "367520")?.buildID == "1")
        #expect(steam.app(installDir: "HOLLOW KNIGHT")?.buildID == "1")
        #expect(steam.installFolder(appID: "367520") == first)
        #expect(steam.installFolder(appID: "413150") == stardew)
        #expect(steam.installFolder(named: "Stardew Valley") == stardew)
        #expect(steam.app(installDir: "Baldurs Gate 3")?.id == "1086940")
        #expect(steam.apps().map(\.id) == ["1086940", "367520", "413150"])
        #expect(steam.games().map(\.id) == ["367520", "413150"])
        #expect(steam.app(id: "999") == nil && steam.app(installDir: "Nothing") == nil)
    }

    @Test func aScanAnswersLikeSteamAndKeepsWhatItRead() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.addLibrary(fake.drive)
        try fake.fixture.addLibrary(fake.scratch.url("Gone/SteamLibrary"), connected: false)
        try fake.fixture.install(appID: "367520", name: "Hollow Knight", buildID: "1")
        try fake.fixture.install(appID: "367520", name: "Hollow Knight", buildID: "2", in: fake.drive)
        try fake.fixture.install(appID: "413150", name: "Stardew Valley", in: fake.drive)
        try fake.fixture.install(appID: "228980", name: "Steamworks Common Redistributables", installDir: "Steamworks Shared", macApp: false)
        let steam = fake.steam
        let scan = steam.scan()
        #expect(scan.libraries == steam.libraries())
        #expect(scan.connectedLibraries.count == 2)
        #expect(scan.apps == steam.apps())
        #expect(scan.games == steam.games())
        for id in ["367520", "413150", "228980", "999"] {
            #expect(scan.app(id: id) == steam.app(id: id))
            #expect(scan.installFolder(appID: id) == steam.installFolder(appID: id))
        }
        for dir in ["hollow knight", "Stardew Valley", "Nothing"] {
            #expect(scan.app(installDir: dir) == steam.app(installDir: dir))
            #expect(scan.installFolder(named: dir) == steam.installFolder(named: dir))
        }
        let stardewFolder = fake.drive.appending(path: "steamapps/common/Stardew Valley/Contents/MacOS", directoryHint: .isDirectory)
        #expect(scan.app(containing: stardewFolder)?.id == "413150")
        #expect(scan.app(containing: fake.root) == nil)
        // A game installed after the scan is in the next one only, and cached lookups survive manifest removal.
        try FileManager.default.removeItem(at: fake.drive.appending(path: "steamapps/appmanifest_413150.acf"))
        #expect(scan.app(containing: stardewFolder)?.id == "413150")
        try fake.fixture.install(appID: "1569580", name: "Blue Prince")
        #expect(scan.app(id: "1569580") == nil)
        #expect(steam.scan().app(id: "1569580")?.name == "Blue Prince")
    }

    @Test func aFolderCopiedInWithoutAManifestIsFoundByName() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        let folder = fake.root.appending(path: "steamapps/common/Stardew Valley", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(fake.steam.installFolder(named: "Stardew Valley") == folder)
        #expect(fake.steam.app(installDir: "Stardew Valley") == nil)
    }

    @Test func findsTheAppAFolderIsIn() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        let folder = try fake.fixture.install(appID: "413150", name: "Stardew Valley", buildID: "7", targetBuildID: "8")
        let inside = folder.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let app = try #require(Steam.app(containing: inside))
        #expect(app.id == "413150" && app.buildID == "7" && app.isUpdatePending)
        #expect(Steam.app(containing: folder)?.id == "413150")
        #expect(Steam.app(containing: fake.root) == nil)
        #expect(Steam.app(containing: fake.root.appending(path: "steamapps/common/Other")) == nil)
    }

    @Test func findsTheAppAFolderIsInOnlyInSteamsOwnLibraries() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.addLibrary(fake.drive)
        let folder = try fake.fixture.install(appID: "413150", name: "Stardew Valley", in: fake.drive)
        let inside = folder.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        #expect(fake.steam.app(containing: inside)?.id == "413150")
        #expect(fake.steam.app(containing: inside)?.library.standardizedFileURL == fake.drive.standardizedFileURL)
        #expect(fake.steam.app(containing: fake.drive) == nil)
        // A backup copy of a library that this Steam doesn't list.
        let backup = try SteamFixture(root: fake.scratch.url("Backup"))
        let copy = try backup.install(appID: "367520", name: "Hollow Knight")
        #expect(Steam.app(containing: copy)?.id == "367520")
        #expect(fake.steam.app(containing: copy) == nil)
    }

    @Test func findsTheAppAFolderIsInThroughTheAppsPathRule() throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        let bottle = scratch.url("Bottle")
        try scratch.folder("Bottle/drive_c/Steam/steamapps")
        try scratch.folder("Bottle/drive_c/Games/steamapps/common/Hollow Knight/hollow_knight_Data")
        try scratch.write("Bottle/drive_c/Steam/steamapps/libraryfolders.vdf", #"""
        "libraryfolders" { "0" { "path" "C:\\Steam" } "1" { "path" "C:\\Games" } }
        """#)
        try scratch.write("Bottle/drive_c/Games/steamapps/appmanifest_367520.acf", #"""
        "AppState" { "appid" "367520" "name" "Hollow Knight" "installdir" "Hollow Knight" "StateFlags" "4" }
        """#)
        let steam = Steam(root: bottle.appending(path: "drive_c/Steam")) { path in
            guard path.hasPrefix(#"C:\"#) else { return nil }
            return bottle.appending(path: "drive_c/" + path.dropFirst(3).replacingOccurrences(of: #"\"#, with: "/"))
        }
        let inside = scratch.url("Bottle/drive_c/Games/steamapps/common/hollow knight/hollow_knight_Data")
        #expect(steam.app(containing: inside)?.id == "367520")
        #expect(steam.app(containing: scratch.url("Bottle/drive_c/Games/steamapps/common/Other")) == nil)
    }

    @Test func findsTheMacApp() throws {
        let scratch = try Scratch()
        defer { scratch.clean() }
        // Windows build: none.
        try scratch.write("Win/Game.exe", "MZ")
        #expect(SteamApp.macApp(in: scratch.url("Win")) == nil)
        // The folder is the app (Stardew Valley).
        try scratch.folder("Stardew/Contents/MacOS")
        #expect(SteamApp.macApp(in: scratch.url("Stardew")) == scratch.url("Stardew"))
        // Top level wins over deeper, first by name; bundles must be directories with Contents/MacOS.
        try scratch.write("Game/0Fake.app", "not a dir")
        try scratch.folder("Game/0Incomplete.app/Contents")
        try scratch.folder("Game/B.app/Contents/MacOS")
        try scratch.folder("Game/A.app/Contents/MacOS")
        try scratch.folder("Game/Deep/Z.app/Contents/MacOS")
        #expect(SteamApp.macApp(in: scratch.url("Game"))?.lastPathComponent == "A.app")
        // Helper bundles are deprioritized even if shallower or alphabetically earlier.
        try scratch.folder("Helpers/ACrashReporter.app/Contents/MacOS")
        try scratch.folder("Helpers/BUpdater.app/Contents/MacOS")
        try scratch.folder("Helpers/sub/Game.app/Contents/MacOS")
        #expect(SteamApp.macApp(in: scratch.url("Helpers"))?.lastPathComponent == "Game.app")
        // Helper bundle is still returned when no other .app exists.
        try scratch.folder("OnlyHelper/GameLauncher.app/Contents/MacOS")
        #expect(SteamApp.macApp(in: scratch.url("OnlyHelper"))?.lastPathComponent == "GameLauncher.app")
        // Symlinks are never followed during BFS.
        try scratch.folder("Target/Evil.app/Contents/MacOS")
        try scratch.folder("Symlinked")
        try FileManager.default.createSymbolicLink(
            at: scratch.url("Symlinked/ASymlink.app"),
            withDestinationURL: scratch.url("Target/Evil.app")
        )
        try FileManager.default.createSymbolicLink(
            at: scratch.url("Symlinked/SubLink"),
            withDestinationURL: scratch.url("Target")
        )
        #expect(SteamApp.macApp(in: scratch.url("Symlinked")) == nil)
        // Up to three folders down.
        try scratch.folder("Nested/one/two/Game.app/Contents/MacOS")
        #expect(SteamApp.macApp(in: scratch.url("Nested"))?.lastPathComponent == "Game.app")
        try scratch.folder("TooDeep/a/b/c/Game.app/Contents/MacOS")
        #expect(SteamApp.macApp(in: scratch.url("TooDeep")) == nil)
    }

    @Test func readsLibraryCacheAssetsAndCloudSavesFolder() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        // Flat layout + blur ignored
        try fake.scratch.write("Steam/appcache/librarycache/413150_library_600x900.jpg", "cover1x")
        try fake.scratch.write("Steam/appcache/librarycache/413150_library_hero_blur.jpg", "blur")
        try fake.scratch.write("Steam/appcache/librarycache/413150_library_hero.jpg", "hero")
        try fake.scratch.write("Steam/appcache/librarycache/413150_logo.png", "logo")
        try fake.scratch.write("Steam/appcache/librarycache/413150_header.jpg", "header")
        let flat = fake.steam.libraryCacheAssets(for: "413150")
        #expect(flat.cover?.lastPathComponent == "413150_library_600x900.jpg")
        #expect(flat.hero?.lastPathComponent == "413150_library_hero.jpg")
        #expect(flat.logo?.lastPathComponent == "413150_logo.png")
        #expect(flat.header?.lastPathComponent == "413150_header.jpg")

        // Subfolder layout + _2x preferred over 1x
        try fake.scratch.write("Steam/appcache/librarycache/413150/hash123/library_600x900_2x.jpg", "cover2x")
        let upgraded = fake.steam.libraryCacheAssets(for: "413150")
        #expect(upgraded.cover?.lastPathComponent == "library_600x900_2x.jpg")
        #expect(fake.steam.libraryCacheAssets(for: "../evil") == SteamStore.Assets())

        // Cloud saves folder
        try fake.fixture.signIn(steamID: "76561198000000001")
        #expect(fake.steam.cloudSavesFolder(for: "413150") == nil)
        let accountID = try #require(SteamUser(id: "76561198000000001").accountID)
        try fake.scratch.folder("Steam/userdata/\(accountID)/413150/remote")
        let user = try #require(fake.steam.users().first)
        #expect(fake.steam.cloudSavesFolder(for: "413150")?.lastPathComponent == "remote")
        #expect(fake.steam.cloudSavesFolder(for: "413150", user: user) == fake.steam.cloudSavesFolder(for: "413150", accountID: accountID))
        #expect(fake.steam.cloudSavesFolder(for: "../evil") == nil)
    }
}

struct SteamUserTests {
    @Test func readsAccountsMostRecentFirst() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.signIn(steamID: "76561198000000001", accountName: "first", personaName: "First")
        try fake.fixture.signIn(steamID: "76561198032678845", accountName: "second", personaName: "Second", remembersPassword: false)
        let users = fake.steam.users()
        #expect(users.map(\.accountName) == ["second", "first"])
        #expect(users[0].isMostRecent && !users[1].isMostRecent)
        #expect(users[1].remembersPassword && !users[0].remembersPassword)
        #expect(users[0].accountID == 72_413_117)
        #expect(users[0].lastSignIn == Date(timeIntervalSince1970: 1_764_000_000))
        #expect(fake.steam.userdataFolders().map(\.lastPathComponent) == ["39734273", "72413117"])
        #expect(fake.steam.userdataFolder(accountID: 72_413_117).path.hasSuffix("/Steam/userdata/72413117"))
        #expect(SteamUser(id: "12").accountID == nil)
    }

    @Test func signedInNeedsARememberedAccountAndASessionThatDidntEndSignedOut() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        #expect(!fake.steam.isSignedIn)
        try fake.fixture.signIn(remembersPassword: false)
        #expect(!fake.steam.isSignedIn)
        try fake.fixture.signIn(steamID: "76561198000000002")
        #expect(fake.steam.isSignedIn)
        // Most recent user has remembersPassword = false -> not signed in even if older user remembers.
        try fake.fixture.signIn(steamID: "76561198000000003", remembersPassword: false)
        #expect(!fake.steam.isSignedIn)
        // When no user has MostRecent = 1, fall back to any remembered user.
        try fake.scratch.write("Steam/config/loginusers.vdf", """
        "users"
        {
            "76561198000000002" { "AccountName" "two" "RememberPassword" "1" "MostRecent" "0" }
            "76561198000000003" { "AccountName" "three" "RememberPassword" "0" "MostRecent" "0" }
        }
        """)
        #expect(fake.steam.isSignedIn)
        try fake.fixture.signOut()
        #expect(!fake.steam.isSignedIn)
    }

    @Test func aConnectionLogWithBytesThatArentUTF8StillSaysSignedOut() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.signIn()
        let logs = fake.root.appending(path: "logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        // A long log whose middle has a byte that isn't UTF-8, ending signed out.
        var log = Data(String(repeating: "[2026-11-24 06:00:56] [Logged On, 4, 15] [U:1:72413117] ok\n", count: 20_000).utf8)
        log.append(contentsOf: [0xFF, 0xFE, 0x0A])
        log.append(Data(String(repeating: "[2026-11-24 06:00:57] [Connecting, 0, 0] nothing\n", count: 100).utf8))
        log.append(Data("[2026-11-25 10:00:00] [Logged Off, 0, 0] [U:1:0] Log session ended\n".utf8))
        try log.write(to: logs.appending(path: "connection_log.txt"))
        #expect(!fake.steam.isSignedIn)
        // Only the end is read.
        let tail = try #require(Steam.tail(of: logs.appending(path: "connection_log.txt"), bytes: 70))
        #expect(tail.hasSuffix("[U:1:0] Log session ended\n") && !tail.contains("72413117"))
        #expect(Steam.tail(of: logs.appending(path: "missing.txt"), bytes: 70) == nil)
    }

    @Test func readsHowTheLastSessionEnded() {
        let replaced = """
        [2026-11-24 06:00:56] [Logged On, 4, 15] [U:1:72413117] RecvMsgClientLogOnResponse() : processing complete
        [2026-11-24 08:56:29] [Logged On, 4, 15] [U:1:72413117] RecvMsgClientLoggedOff('Session Replaced')
        [2026-11-24 08:57:16] [Logged Off, 0, 0] [U:1:72413117] Log session ended
        """
        #expect(!Steam.lastSessionSignedOut(replaced))
        #expect(Steam.lastSessionSignedOut(replaced + "\n[2026-11-24 09:01:00] [Connecting, 0, 0] [U:1:0] Log session ended\n"))
        #expect(!Steam.lastSessionSignedOut(""))
    }
}

struct SteamLinkTests {
    @Test func links() {
        #expect(SteamLink.run(appID: "413150").absoluteString == "steam://rungameid/413150")
        #expect(SteamLink.libraryPage(appID: "413150").absoluteString == "steam://nav/games/details/413150")
        #expect(SteamLink.install(appID: "1").absoluteString == "steam://install/1")
        #expect(SteamLink.storePage(appID: "1").absoluteString == "steam://store/1")
        #expect(SteamLink.webStorePage(appID: "367520")?.absoluteString == "https://store.steampowered.com/app/367520/")
        #expect(SteamLink.webStorePage(appID: "abc") == nil)
        #expect(SteamLink.webStorePage(appID: "") == nil)
        #expect(SteamLink.webStorePage(appID: "٣٦٧٥٢٠") == nil)
        // Whitespace and invalid URL characters never crash.
        #expect(SteamLink.run(appID: "my game\n/..").absoluteString == "steam://rungameid/my%20game%0A%2F..")
        #expect(SteamLink.libraryPage(appID: " 413150 ").absoluteString == "steam://nav/games/details/413150")
        #expect(SteamLink.install(appID: "a b").absoluteString == "steam://install/a%20b")
        #expect(SteamLink.storePage(appID: "").absoluteString == "steam://store/")
    }
}
