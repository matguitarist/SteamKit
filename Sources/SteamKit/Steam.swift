import Foundation

/// The Steam client's folder on this Mac, and what it knows: its libraries, the games installed in
/// them, and the accounts that signed in. Every read goes through `root`, so tests and self-tests
/// point it at a fake Steam folder (`SteamFixture`).
///
/// Reads small files on the caller's thread: call it off the main actor.
public struct Steam: Sendable {
    /// Steam's own folder, holding `steamapps`, `config`, `userdata` and `logs`.
    public let root: URL
    /// Turns a library path from libraryfolders.vdf into a folder on this Mac. Steam in a CrossOver
    /// bottle writes Windows paths ("C:\\Games\\SteamLibrary"); the app maps them into the bottle.
    public let mapPath: @Sendable (String) -> URL?

    public init(root: URL = Steam.defaultRoot, mapPath: (@Sendable (String) -> URL?)? = nil) {
        self.root = root
        self.mapPath = mapPath ?? { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// ~/Library/Application Support/Steam, where Steam for Mac keeps its data and first library.
    public static var defaultRoot: URL { defaultRoot(home: FileManager.default.homeDirectoryForCurrentUser) }

    /// Steam's folder for another home folder (a test's).
    public static func defaultRoot(home: URL) -> URL {
        home.appending(path: "Library/Application Support/Steam", directoryHint: .isDirectory)
    }

    /// Whether Steam has a library here: its `steamapps` folder exists.
    public var isInstalled: Bool { Self.exists(root.appending(path: "steamapps")) }

    // MARK: - Libraries

    /// Every library Steam knows, in libraryfolders.vdf's order, each once, with Steam's own folder
    /// first when the file doesn't list it. Libraries on a drive that isn't connected are kept, with
    /// `isReachable` false, so an app can keep their games. Without the file, Steam's own folder
    /// when it has a `steamapps` folder.
    public func libraries() -> [SteamLibrary] {
        var libraries: [SteamLibrary] = []
        func add(_ folder: URL, label: String = "", apps: [String: Int64] = [:]) {
            let key = Self.libraryKey(for: folder)
            if let index = libraries.firstIndex(where: { Self.libraryKey(for: $0.folder) == key }) {
                if libraries[index].label.isEmpty, !label.isEmpty {
                    libraries[index].label = label
                }
                libraries[index].apps.merge(apps) { old, _ in old }
            } else {
                libraries.append(SteamLibrary(folder: folder, label: label, apps: apps))
            }
        }
        if let file = KeyValues.read(root.appending(path: "steamapps/libraryfolders.vdf")) {
            // Older Steam wrote "LibraryFolders" with "1" "<path>" entries next to its settings.
            let list = file["libraryfolders"] ?? file
            for (key, entry) in list.pairs {
                switch entry {
                case .text(let path):
                    guard Int(key) != nil, let folder = mapPath(path) else { continue }
                    add(folder)
                case .block:
                    guard let path = entry["path"]?.string, let folder = mapPath(path) else { continue }
                    var apps: [String: Int64] = [:]
                    for (id, size) in entry["apps"]?.pairs ?? [] { apps[id] = size.int64 ?? 0 }
                    add(folder, label: entry["label"]?.string ?? "", apps: apps)
                }
            }
        }
        let rootKey = Self.libraryKey(for: root)
        if !libraries.contains(where: { Self.libraryKey(for: $0.folder) == rootKey }), isInstalled {
            libraries.insert(SteamLibrary(folder: root, label: "", apps: [:]), at: 0)
        }
        return libraries
    }

    /// Canonical library key: resolves symlinks and normalizes case on case-insensitive volumes.
    static func libraryKey(for url: URL) -> String {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let path = resolved.path(percentEncoded: false)
        var probe = resolved
        while !exists(probe), probe.path(percentEncoded: false) != "/" {
            probe.deleteLastPathComponent()
        }
        let isCaseSensitive = (try? probe.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false
        return isCaseSensitive ? path : path.lowercased()
    }

    // MARK: - Installed apps

    /// Every app with a manifest in a connected library, whatever its state (still downloading,
    /// Steam's own tools), each app once (the first library wins), by name.
    public func apps() -> [SteamApp] { scan().apps }

    /// The games: fully installed apps that aren't Steam's own tools (redistributables, Proton,
    /// the Linux runtimes), by name.
    public func games() -> [SteamApp] { scan().games }

    /// Reads libraryfolders.vdf and every manifest once, for an app that asks several questions
    /// (a library screen, a lookup per game): ask the scan instead of calling `apps()`,
    /// `app(installDir:)` and the rest again, which each read the files anew.
    public func scan() -> SteamScan {
        SteamScan(libraries: libraries())
    }

    /// The app with this ID, if a connected library has its manifest (in any state).
    public func app(id: String) -> SteamApp? {
        guard SteamApp.isValidID(id) else { return nil }
        for library in libraries() where library.isReachable {
            if let app = SteamApp.read(library.steamapps.appending(path: "appmanifest_\(id).acf"), library: library.folder) {
                return app
            }
        }
        return nil
    }

    /// The app installed in `steamapps/common/<installDir>`, ignoring case.
    public func app(installDir: String) -> SteamApp? { scan().app(installDir: installDir) }

    /// The install folder of an app, when its manifest and folder are both there.
    public func installFolder(appID: String) -> URL? {
        app(id: appID).map(\.folder).flatMap { Self.exists($0) ? $0 : nil }
    }

    /// `steamapps/common/<name>` in the first connected library that has it, with or without a
    /// manifest (a game copied in by hand still counts).
    public func installFolder(named name: String) -> URL? {
        for library in libraries() where library.isReachable {
            let folder = library.common.appending(path: name, directoryHint: .isDirectory)
            if Self.exists(folder) { return folder }
        }
        return nil
    }

    /// The app whose install folder holds `folder` (".../steamapps/common/Stardew Valley/Contents/MacOS"),
    /// in one of this Steam's connected libraries (`libraries()`, so `mapPath` applies), ignoring
    /// case. Nil when the folder isn't inside one of them or no manifest there names it.
    public func app(containing folder: URL) -> SteamApp? {
        let parts = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        for library in libraries() where library.isReachable {
            let common = library.common.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            guard parts.count > common.count,
                  zip(common, parts).allSatisfy({ $0.caseInsensitiveCompare($1) == .orderedSame }) else { continue }
            let installDir = parts[common.count]
            if let app = library.manifests().first(where: { $0.installDir.caseInsensitiveCompare(installDir) == .orderedSame }) {
                return app
            }
        }
        return nil
    }

    /// The app whose install folder holds `folder`, from the manifest next to it, in any folder
    /// named `steamapps/common`, whatever Steam lists: it ignores `root` and `mapPath`. Prefer
    /// `Steam(root:mapPath:).app(containing:)`, which only answers for Steam's own libraries. Nil when
    /// the folder isn't under `steamapps/common/<folder>` or nothing there names it.
    public static func app(containing folder: URL) -> SteamApp? {
        let parts = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard let at = parts.lastIndex(where: { $0.caseInsensitiveCompare("steamapps") == .orderedSame }),
              at + 2 < parts.count, parts[at + 1].caseInsensitiveCompare("common") == .orderedSame else { return nil }
        let installDir = parts[at + 2]
        let library = URL(fileURLWithPath: NSString.path(withComponents: Array(parts[..<at])), isDirectory: true)
        return SteamLibrary(folder: library, label: "", apps: [:]).manifests()
            .first { $0.installDir.caseInsensitiveCompare(installDir) == .orderedSame }
    }

    // MARK: - Offline cache and Cloud saves

    /// Offline artwork cached by the Steam client in `appcache/librarycache/` (both flat
    /// `<appID>_*.jpg` files and the `<appID>/` subfolder layout), preferring `_2x` assets and
    /// skipping `_blur` backgrounds.
    public func libraryCacheAssets(for appID: String) -> SteamStore.Assets {
        guard SteamApp.isValidID(appID) else { return SteamStore.Assets() }
        let fileManager = FileManager.default
        let cacheDir = root.appending(path: "appcache/librarycache", directoryHint: .isDirectory)

        var bestCover: (rank: Int, url: URL)?
        var bestHero: (rank: Int, url: URL)?
        var bestLogo: (rank: Int, url: URL)?
        var bestHeader: (rank: Int, url: URL)?

        func consider(stem: String, url: URL) {
            let lower = stem.lowercased()
            guard !lower.contains("blur") else { return }
            let is2x = lower.hasSuffix("_2x")
            let rank = is2x ? 2 : 1
            let base = is2x ? String(lower.dropLast(3)) : lower

            if base == "library_600x900" || base == "library_capsule" {
                let score = rank * 10 + (base == "library_600x900" ? 2 : 1)
                if bestCover == nil || score > bestCover!.rank { bestCover = (score, url) }
            } else if base == "library_hero" {
                if bestHero == nil || rank > bestHero!.rank { bestHero = (rank, url) }
            } else if base == "logo" || base == "library_logo" {
                let score = rank * 10 + (base == "logo" ? 2 : 1)
                if bestLogo == nil || score > bestLogo!.rank { bestLogo = (score, url) }
            } else if base == "header" {
                if bestHeader == nil || rank > bestHeader!.rank { bestHeader = (rank, url) }
            }
        }

        let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp"]
        func scanFlat() {
            let prefix = "\(appID)_"
            let names = ((try? fileManager.contentsOfDirectory(atPath: cacheDir.path(percentEncoded: false))) ?? []).sorted()
            for name in names where name.hasPrefix(prefix) {
                let url = cacheDir.appending(path: name)
                let ext = url.pathExtension.lowercased()
                guard imageExtensions.contains(ext) else { continue }
                let fileStem = url.deletingPathExtension().lastPathComponent
                consider(stem: String(fileStem.dropFirst(prefix.count)), url: url)
            }
        }

        func scanSubfolder(_ dir: URL, depth: Int) {
            let names = ((try? fileManager.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [])
                .filter { !$0.hasPrefix(".") }.sorted()
            for name in names {
                let url = dir.appending(path: name)
                guard let attrs = try? fileManager.attributesOfItem(atPath: url.path(percentEncoded: false)),
                      let type = attrs[.type] as? FileAttributeType else { continue }
                if type == .typeRegular {
                    guard imageExtensions.contains(url.pathExtension.lowercased()) else { continue }
                    consider(stem: url.deletingPathExtension().lastPathComponent, url: url)
                } else if type == .typeDirectory, depth == 0 {
                    scanSubfolder(url, depth: 1)
                }
            }
        }

        scanFlat()
        let appDir = cacheDir.appending(path: appID, directoryHint: .isDirectory)
        if Self.exists(appDir) {
            scanSubfolder(appDir, depth: 0)
        }

        return SteamStore.Assets(
            cover: bestCover?.url,
            hero: bestHero?.url,
            logo: bestLogo?.url,
            header: bestHeader?.url
        )
    }

    /// The Steam Cloud save folder (`userdata/<accountID>/<appID>/remote`) for `user` (or the most
    /// recent user when `user` is nil), if it exists on disk.
    public func cloudSavesFolder(for appID: String, user: SteamUser? = nil) -> URL? {
        guard SteamApp.isValidID(appID) else { return nil }
        if let user {
            guard let accountID = user.accountID else { return nil }
            return cloudSavesFolder(for: appID, accountID: accountID)
        }
        if let accountID = users().first?.accountID {
            return cloudSavesFolder(for: appID, accountID: accountID)
        }
        for folder in userdataFolders() {
            let remote = folder.appending(path: "\(appID)/remote", directoryHint: .isDirectory)
            if Self.exists(remote) { return remote }
        }
        return nil
    }

    /// The Steam Cloud save folder (`userdata/<accountID>/<appID>/remote`), if it exists on disk.
    public func cloudSavesFolder(for appID: String, accountID: UInt32) -> URL? {
        guard SteamApp.isValidID(appID) else { return nil }
        let remote = userdataFolder(accountID: accountID).appending(path: "\(appID)/remote", directoryHint: .isDirectory)
        return Self.exists(remote) ? remote : nil
    }

    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }
}

/// What Steam had installed when `Steam.scan()` read it: its libraries and every manifest in the
/// connected ones. Its answers match `Steam`'s methods of the same name at that moment; reading the
/// disk again takes a new scan. Only `installFolder` looks at the disk (whether the folder is there).
public struct SteamScan: Sendable {
    /// Every library, as `Steam.libraries()` gives them, connected or not.
    public let libraries: [SteamLibrary]
    /// The libraries whose `steamapps` folder was there, in the same order.
    public let connectedLibraries: [SteamLibrary]
    /// Every app with a manifest in a connected library, each once (the first library wins), by name.
    public let apps: [SteamApp]
    private let byID: [String: SteamApp]
    private let byInstallDir: [String: SteamApp]
    private let libraryLookups: [(commonParts: [String], byInstallDir: [String: SteamApp])]

    /// Reads the manifests of `libraries` that are connected.
    public init(libraries: [SteamLibrary]) {
        self.libraries = libraries
        connectedLibraries = libraries.filter(\.isReachable)
        var byID: [String: SteamApp] = [:]
        var byInstallDir: [String: SteamApp] = [:]
        var libraryLookups: [(commonParts: [String], byInstallDir: [String: SteamApp])] = []
        var apps: [SteamApp] = []
        for library in connectedLibraries {
            let manifests = library.manifests()
            var perLibraryDirs: [String: SteamApp] = [:]
            for app in manifests {
                let dirKey = app.installDir.lowercased()
                if perLibraryDirs[dirKey] == nil {
                    perLibraryDirs[dirKey] = app
                }
                if byID[app.id] == nil {
                    byID[app.id] = app
                    if byInstallDir[dirKey] == nil {
                        byInstallDir[dirKey] = app
                    }
                    apps.append(app)
                }
            }
            let commonParts = library.common.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            libraryLookups.append((commonParts: commonParts, byInstallDir: perLibraryDirs))
        }
        self.byID = byID
        self.byInstallDir = byInstallDir
        self.libraryLookups = libraryLookups
        self.apps = apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Fully installed apps that aren't Steam's own tools, by name.
    public var games: [SteamApp] { apps.filter { $0.isFullyInstalled && !$0.isSteamTool } }

    /// The app with this ID, in any state.
    public func app(id: String) -> SteamApp? { byID[id] }

    /// The app installed in `steamapps/common/<installDir>`, ignoring case, in O(1).
    public func app(installDir: String) -> SteamApp? {
        byInstallDir[installDir.lowercased()]
    }

    /// The app whose install folder holds `folder`, answered from cached scan data.
    public func app(containing folder: URL) -> SteamApp? {
        let parts = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        for entry in libraryLookups {
            guard parts.count > entry.commonParts.count,
                  zip(entry.commonParts, parts).allSatisfy({ $0.caseInsensitiveCompare($1) == .orderedSame }) else { continue }
            let installDir = parts[entry.commonParts.count].lowercased()
            if let app = entry.byInstallDir[installDir] {
                return app
            }
        }
        return nil
    }

    /// The install folder of an app, when its manifest was read and its folder is there now.
    public func installFolder(appID: String) -> URL? {
        app(id: appID).map(\.folder).flatMap { Steam.exists($0) ? $0 : nil }
    }

    /// `steamapps/common/<name>` in the first connected library that has it now, with or without a manifest.
    public func installFolder(named name: String) -> URL? {
        connectedLibraries.lazy.map { $0.common.appending(path: name, directoryHint: .isDirectory) }.first(where: Steam.exists)
    }
}

/// One Steam library folder: the folder holding `steamapps`.
public struct SteamLibrary: Sendable, Equatable {
    public var folder: URL
    /// The name the person gave it in Steam's storage settings; often empty.
    public var label: String
    /// App IDs libraryfolders.vdf lists in it, with their size in bytes. Known even when the drive
    /// isn't connected.
    public var apps: [String: Int64]

    public init(folder: URL, label: String = "", apps: [String: Int64] = [:]) {
        self.folder = folder
        self.label = label
        self.apps = apps
    }

    public var steamapps: URL { folder.appending(path: "steamapps", directoryHint: .isDirectory) }
    public var common: URL { steamapps.appending(path: "common", directoryHint: .isDirectory) }

    /// Whether its `steamapps` folder is there (false for an unplugged drive). Reads the disk.
    public var isReachable: Bool { Steam.exists(steamapps) }

    /// The apps whose manifest is in this library, in file name order.
    public func manifests() -> [SteamApp] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: steamapps.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasPrefix("appmanifest_") && $0.hasSuffix(".acf") }.sorted()
            .compactMap { SteamApp.read(steamapps.appending(path: $0), library: folder) }
    }
}
