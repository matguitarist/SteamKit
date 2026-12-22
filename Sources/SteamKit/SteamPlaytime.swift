import Foundation

/// How long an account played a game and when it last did, as Steam counted it on every computer.
public struct SteamPlaytime: Sendable, Equatable {
    /// Steam counts whole minutes.
    public var minutes: Int
    public var lastPlayed: Date?

    public init(minutes: Int, lastPlayed: Date? = nil) {
        self.minutes = minutes
        self.lastPlayed = lastPlayed
    }

    public var seconds: TimeInterval { TimeInterval(minutes) * 60 }
}

extension Steam {
    /// What Steam counted, by app ID, uninstalled games too, for the account that signed in last. When that account
    /// has no folder here, the most any account played each game. Games never played are left out.
    public func playtimes() -> [String: SteamPlaytime] {
        if let account = users().first?.accountID, userdataFolders().contains(where: { $0.lastPathComponent == String(account) }) {
            return playtimes(accountID: account)
        }
        return userdataFolders().map(Self.playtimes(userdata:)).reduce(into: [:]) { all, plays in
            all.merge(plays) { a, b in
                SteamPlaytime(minutes: max(a.minutes, b.minutes), lastPlayed: [a.lastPlayed, b.lastPlayed].compactMap(\.self).max())
            }
        }
    }

    /// What Steam counted for one account, by app ID.
    public func playtimes(accountID: UInt32) -> [String: SteamPlaytime] {
        Self.playtimes(userdata: userdataFolder(accountID: accountID))
    }

    /// config/localconfig.vdf: UserLocalConfigStore › Software › Valve › Steam › apps › <app ID> ›
    /// Playtime (minutes), LastPlayed (Unix time).
    static func playtimes(userdata: URL) -> [String: SteamPlaytime] {
        let file = KeyValues.read(userdata.appending(path: "config/localconfig.vdf"))
        let apps = file?["UserLocalConfigStore"]?["Software"]?["Valve"]?["Steam"]?["apps"]
        var result: [String: SteamPlaytime] = [:]
        for (id, app) in apps?.pairs ?? [] {
            let minutes = max(app["Playtime"]?.int ?? 0, 0)
            // Steam writes 0 or a day in 1970 for "never".
            let last = app["LastPlayed"]?.int64.flatMap { $0 > 1_000_000_000 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
            if minutes > 0 || last != nil { result[id] = SteamPlaytime(minutes: minutes, lastPlayed: last) }
        }
        return result
    }
}
