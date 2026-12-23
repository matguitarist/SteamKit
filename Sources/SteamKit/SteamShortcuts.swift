import Foundation

/// A non-Steam game or app added to Steam (`userdata/<id>/config/shortcuts.vdf`).
public struct SteamShortcut: Sendable, Equatable, Identifiable {
    /// 32-bit shortcut app ID stored in `shortcuts.vdf`, when present.
    public var appID: UInt32?
    public var name: String
    public var exe: String
    public var startDir: String
    public var icon: String?
    public var shortcutPath: String?
    public var launchOptions: String
    public var isHidden: Bool
    public var allowDesktopConfig: Bool
    public var allowOverlay: Bool
    public var openVR: Bool
    public var lastPlayed: Date?
    public var tags: [String]

    public var id: String { appID.map(String.init) ?? "\(name)\0\(exe)" }

    /// 64-bit game ID Steam uses for `steam://rungameid/<gameID>`; nil when `appID` is missing.
    public var gameID: UInt64? {
        appID.map { (UInt64($0) << 32) | 0x0200_0000 }
    }

    /// `steam://rungameid/<gameID>` link that starts this shortcut through Steam.
    public var runURL: URL? {
        gameID.map { SteamLink.run(appID: String($0)) }
    }

    public init(appID: UInt32? = nil, name: String, exe: String, startDir: String = "", icon: String? = nil,
                shortcutPath: String? = nil, launchOptions: String = "", isHidden: Bool = false,
                allowDesktopConfig: Bool = true, allowOverlay: Bool = true, openVR: Bool = false,
                lastPlayed: Date? = nil, tags: [String] = []) {
        self.appID = appID
        self.name = name
        self.exe = exe
        self.startDir = startDir
        self.icon = icon
        self.shortcutPath = shortcutPath
        self.launchOptions = launchOptions
        self.isHidden = isHidden
        self.allowDesktopConfig = allowDesktopConfig
        self.allowOverlay = allowOverlay
        self.openVR = openVR
        self.lastPlayed = lastPlayed
        self.tags = tags
    }
}

/// Reads Valve's binary `shortcuts.vdf` format tolerantly.
public enum SteamShortcuts {
    /// Reads shortcuts from a `shortcuts.vdf` file; empty when missing or unreadable.
    public static func read(_ url: URL) -> [SteamShortcut] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return parse(data)
    }

    /// Parses binary `shortcuts.vdf` bytes tolerantly; broken or truncated files return whatever was
    /// completely read before the truncation.
    public static func parse(_ data: Data) -> [SteamShortcut] {
        var reader = BinaryVDFReader(bytes: Array(data))
        guard let root = reader.readRoot() else { return [] }
        let shortcutsMap = root.first { $0.key.caseInsensitiveCompare("shortcuts") == .orderedSame }?.value.map ?? root
        return shortcutsMap.compactMap { _, value -> SteamShortcut? in
            guard case let .map(fields) = value else { return nil }
            return shortcut(from: fields)
        }
    }

    private static func shortcut(from fields: [(key: String, value: Value)]) -> SteamShortcut? {
        func string(_ key: String) -> String? {
            for (k, v) in fields where k.caseInsensitiveCompare(key) == .orderedSame {
                if case let .string(s) = v { return s }
            }
            return nil
        }
        func uint32(_ key: String) -> UInt32? {
            for (k, v) in fields where k.caseInsensitiveCompare(key) == .orderedSame {
                if case let .uint32(n) = v { return n }
            }
            return nil
        }
        var tags: [String] = []
        if let tagsEntry = fields.first(where: { $0.key.caseInsensitiveCompare("tags") == .orderedSame }),
           case let .map(tagPairs) = tagsEntry.value {
            for (_, v) in tagPairs {
                if case let .string(tag) = v, !tag.isEmpty { tags.append(tag) }
            }
        }
        let name = string("AppName") ?? string("appname") ?? ""
        let exe = string("Exe") ?? string("exe") ?? ""
        if name.isEmpty && exe.isEmpty { return nil }
        let icon = string("icon").flatMap { $0.isEmpty ? nil : $0 }
        let shortcutPath = string("ShortcutPath").flatMap { $0.isEmpty ? nil : $0 }
        let lastPlayTime = uint32("LastPlayTime") ?? 0
        let lastPlayed = lastPlayTime > 0 ? Date(timeIntervalSince1970: TimeInterval(lastPlayTime)) : nil

        return SteamShortcut(
            appID: uint32("appid"),
            name: name,
            exe: exe,
            startDir: string("StartDir") ?? "",
            icon: icon,
            shortcutPath: shortcutPath,
            launchOptions: string("LaunchOptions") ?? "",
            isHidden: (uint32("IsHidden") ?? 0) != 0,
            allowDesktopConfig: (uint32("AllowDesktopConfig") ?? 1) != 0,
            allowOverlay: (uint32("AllowOverlay") ?? 1) != 0,
            openVR: (uint32("OpenVR") ?? 0) != 0,
            lastPlayed: lastPlayed,
            tags: tags
        )
    }

    private enum Value {
        case map([(key: String, value: Value)])
        case string(String)
        case uint32(UInt32)
        case other

        var map: [(key: String, value: Value)]? {
            if case let .map(entries) = self { return entries }
            return nil
        }
    }

    private struct BinaryVDFReader {
        let bytes: [UInt8]
        var index = 0
        static let maxDepth = 32

        mutating func readRoot() -> [(key: String, value: Value)]? {
            readMap(depth: 0)
        }

        private mutating func readMap(depth: Int) -> [(key: String, value: Value)]? {
            guard depth <= Self.maxDepth else { return nil }
            var entries: [(key: String, value: Value)] = []
            while index < bytes.count {
                let type = bytes[index]
                index += 1
                if type == 0x08 {
                    return entries
                }
                guard let key = readCString() else { return entries }
                switch type {
                case 0x00:
                    guard let child = readMap(depth: depth + 1) else { return entries }
                    entries.append((key, .map(child)))
                case 0x01:
                    guard let text = readCString() else { return entries }
                    entries.append((key, .string(text)))
                case 0x02:
                    guard let val = readUInt32() else { return entries }
                    entries.append((key, .uint32(val)))
                case 0x03, 0x04, 0x06:
                    guard skip(4) else { return entries }
                    entries.append((key, .other))
                case 0x05:
                    guard skipWideString() else { return entries }
                    entries.append((key, .other))
                case 0x07, 0x0A:
                    guard skip(8) else { return entries }
                    entries.append((key, .other))
                default:
                    return entries
                }
            }
            return entries
        }

        private mutating func readCString() -> String? {
            let start = index
            while index < bytes.count, bytes[index] != 0 {
                index += 1
            }
            guard index < bytes.count else { return nil }
            let text = String(decoding: bytes[start..<index], as: UTF8.self)
            index += 1
            return text
        }

        private mutating func readUInt32() -> UInt32? {
            guard index + 4 <= bytes.count else { return nil }
            let value = UInt32(bytes[index])
                | (UInt32(bytes[index + 1]) << 8)
                | (UInt32(bytes[index + 2]) << 16)
                | (UInt32(bytes[index + 3]) << 24)
            index += 4
            return value
        }

        private mutating func skip(_ count: Int) -> Bool {
            guard index + count <= bytes.count else { return false }
            index += count
            return true
        }

        private mutating func skipWideString() -> Bool {
            while index + 1 < bytes.count {
                if bytes[index] == 0 && bytes[index + 1] == 0 {
                    index += 2
                    return true
                }
                index += 2
            }
            return false
        }
    }
}

extension Steam {
    /// Non-Steam shortcuts for the most recent account (or the first `userdata` folder that has
    /// `config/shortcuts.vdf` when no account is listed).
    public func shortcuts() -> [SteamShortcut] {
        if let account = users().first?.accountID,
           userdataFolders().contains(where: { $0.lastPathComponent == String(account) }) {
            return shortcuts(accountID: account)
        }
        for folder in userdataFolders() {
            let list = SteamShortcuts.read(folder.appending(path: "config/shortcuts.vdf"))
            if !list.isEmpty { return list }
        }
        return []
    }

    /// Non-Steam shortcuts for one account (`userdata/<accountID>/config/shortcuts.vdf`).
    public func shortcuts(accountID: UInt32) -> [SteamShortcut] {
        SteamShortcuts.read(userdataFolder(accountID: accountID).appending(path: "config/shortcuts.vdf"))
    }
}
