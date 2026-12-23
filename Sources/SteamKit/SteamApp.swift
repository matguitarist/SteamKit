import Foundation

/// An app Steam installed, from its `steamapps/appmanifest_<id>.acf`.
public struct SteamApp: Sendable, Equatable, Identifiable {
    /// The app ID ("413150").
    public var id: String
    /// Its name in Steam; the install folder's name when the manifest has none.
    public var name: String
    /// The folder's name under `steamapps/common`.
    public var installDir: String
    /// Steam's StateFlags; nil when the manifest has none.
    public var stateFlags: Int?
    public var buildID: String?
    /// The build Steam will update to; "0" or the same as `buildID` when none is waiting.
    public var targetBuildID: String?
    /// Bytes on disk, as Steam counts them.
    public var sizeOnDisk: Int64?
    public var lastUpdated: Date?
    public var lastPlayed: Date?
    /// The library folder (holding `steamapps`).
    public var library: URL
    /// The whole manifest, for anything else in it.
    public var manifest: KeyValues

    public init(id: String, name: String, installDir: String, stateFlags: Int? = 4, buildID: String? = nil,
                targetBuildID: String? = nil, sizeOnDisk: Int64? = nil, lastUpdated: Date? = nil, lastPlayed: Date? = nil,
                library: URL, manifest: KeyValues = .block([])) {
        self.id = id
        self.name = name
        self.installDir = installDir
        self.stateFlags = stateFlags
        self.buildID = buildID
        self.targetBuildID = targetBuildID
        self.sizeOnDisk = sizeOnDisk
        self.lastUpdated = lastUpdated
        self.lastPlayed = lastPlayed
        self.library = library
        self.manifest = manifest
    }

    /// The app a manifest's text describes; nil without an `appid` and an `installdir`.
    public init?(manifest text: String, library: URL) {
        self.init(KeyValues.parse(text), library: library)
    }

    /// Whether `id` is a non-empty string of ASCII digits (rejects path traversal and non-numeric IDs).
    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }
    }

    init?(_ file: KeyValues, library: URL) {
        guard let state = file["AppState"],
              let id = state["appid"]?.string?.trimmingCharacters(in: .whitespaces), Self.isValidID(id),
              let installDir = state["installdir"]?.string, !installDir.isEmpty else { return nil }
        func date(_ key: String) -> Date? {
            state[key]?.int64.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        }
        let name = state["name"]?.string ?? ""
        self.init(id: id, name: name.isEmpty ? installDir : name, installDir: installDir,
                  stateFlags: state["StateFlags"]?.int, buildID: state["buildid"]?.string,
                  targetBuildID: state["TargetBuildID"]?.string, sizeOnDisk: state["SizeOnDisk"]?.int64,
                  lastUpdated: date("LastUpdated"), lastPlayed: date("LastPlayed"), library: library, manifest: file)
    }

    static func read(_ url: URL, library: URL) -> SteamApp? {
        KeyValues.read(url).flatMap { SteamApp($0, library: library) }
    }

    /// `steamapps/common/<installDir>` in its library.
    public var folder: URL {
        library.appending(path: "steamapps/common", directoryHint: .isDirectory)
            .appending(path: installDir, directoryHint: .isDirectory)
    }

    /// Its manifest file.
    public var manifestFile: URL {
        library.appending(path: "steamapps/appmanifest_\(id).acf")
    }

    /// Steam finished installing it (StateFlags bit 4). Still downloading for the first time, or
    /// uninstalled, is false. A manifest without StateFlags counts as installed.
    public var isFullyInstalled: Bool { stateFlags.map { $0 & 4 != 0 } ?? true }

    /// Steam has a newer build to download: StateFlags bit 2 ("update required"), or a target build
    /// that isn't the installed one. Steam updates it the next time it runs or the game starts.
    public var isUpdatePending: Bool {
        if let flags = stateFlags, flags & 2 != 0 { return true }
        guard let target = targetBuildID, !target.isEmpty, target != "0" else { return false }
        return target != buildID
    }

    /// One of Steam's own tools that sit in steamapps like games: the redistributables, Proton,
    /// the Linux runtimes.
    public var isSteamTool: Bool {
        Self.toolIDs.contains(id) || Self.toolPrefixes.contains { name.hasPrefix($0) }
    }

    static let toolIDs: Set<String> = [
        "228980", "250820", "961940", "1070560", "1391110",
        "1493710", "1628350", "1826330", "2180100", "2348590", "2805730",
    ]
    static let toolPrefixes = ["Steamworks", "Proton", "Steam Linux Runtime"]
    private static let helperBundleKeywords = ["crashreporter", "updater", "launcher", "config", "uninstaller", "helper"]

    /// The Mac app in its install folder: the folder itself when it holds `Contents/MacOS`
    /// (Stardew Valley's does), else the shallowest `.app` up to three folders down, first by name.
    /// Nil for a Windows-only build. Reads the disk.
    public func macApp() -> URL? { Self.macApp(in: folder) }

    /// The Mac app in a folder, as `macApp()`.
    public static func macApp(in folder: URL) -> URL? {
        let fileManager = FileManager.default
        if isDirectory(folder.appending(path: "Contents/MacOS"), fileManager: fileManager) {
            return folder
        }
        var firstHelper: URL?
        var level = [folder]
        for _ in 0..<3 {
            var next: [URL] = []
            for dir in level {
                let names = ((try? fileManager.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? [])
                    .filter { !$0.hasPrefix(".") }.sorted()
                for name in names {
                    // Use .notDirectory so `path` has no trailing slash (lstat follows symlinks with a trailing /).
                    let probe = dir.appending(path: name, directoryHint: .notDirectory)
                    guard let attrs = try? fileManager.attributesOfItem(atPath: probe.path(percentEncoded: false)),
                          let type = attrs[.type] as? FileAttributeType,
                          type == .typeDirectory else { continue }
                    let url = dir.appending(path: name, directoryHint: .isDirectory)
                    if name.lowercased().hasSuffix(".app") {
                        guard isDirectory(url.appending(path: "Contents/MacOS"), fileManager: fileManager) else { continue }
                        if isHelperBundle(name) {
                            if firstHelper == nil { firstHelper = url }
                        } else {
                            return url
                        }
                    } else {
                        next.append(url)
                    }
                }
            }
            if next.isEmpty { break }
            level = next
        }
        return firstHelper
    }

    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDir) && isDir.boolValue
    }

    private static func isHelperBundle(_ name: String) -> Bool {
        let lower = name.lowercased()
        return helperBundleKeywords.contains { lower.contains($0) }
    }

    /// The `steam://` link that has Steam start it.
    public var runURL: URL { SteamLink.run(appID: id) }
}
