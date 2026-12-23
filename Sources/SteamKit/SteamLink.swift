import Foundation

/// Links that have the Steam client do something. Open them with `NSWorkspace.shared.open`.
public enum SteamLink {
    private static let unreserved = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    /// Percent-encodes an app ID segment so spaces or control characters never produce an invalid URL.
    static func sanitizedSegment(_ appID: String) -> String {
        let trimmed = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static func steamURL(host: String, pathPrefix: String = "/", appID: String) -> URL {
        var components = URLComponents()
        components.scheme = "steam"
        components.host = host
        components.percentEncodedPath = pathPrefix + sanitizedSegment(appID)
        return components.url ?? URL(filePath: "/")
    }

    /// Starts the game through Steam, which keeps it updated and signed in, with its overlay and
    /// cloud saves: `steam://rungameid/<id>`. Steam passes no arguments or environment on.
    public static func run(appID: String) -> URL {
        steamURL(host: "rungameid", appID: appID)
    }

    /// The game's page in Steam's library: `steam://nav/games/details/<id>`.
    public static func libraryPage(appID: String) -> URL {
        steamURL(host: "nav", pathPrefix: "/games/details/", appID: appID)
    }

    /// Asks Steam to install the game: `steam://install/<id>`.
    public static func install(appID: String) -> URL {
        steamURL(host: "install", appID: appID)
    }

    /// The game's store page in the Steam client: `steam://store/<id>`.
    public static func storePage(appID: String) -> URL {
        steamURL(host: "store", appID: appID)
    }

    /// The game's store page on the web: `https://store.steampowered.com/app/<id>/`. Nil for an ID
    /// that isn't a number (a non-Steam shortcut's).
    public static func webStorePage(appID: String) -> URL? {
        guard SteamApp.isValidID(appID) else { return nil }
        return URL(string: "https://store.steampowered.com/app/\(appID)/")
    }
}
