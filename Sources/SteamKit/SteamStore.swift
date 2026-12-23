import Foundation

/// The Steam store's public answers, which need no account or key: a game's details
/// (`appdetails`) and its library pictures (`IStoreBrowseService/GetItems`). SteamKit builds the
/// requests and reads the answers; the app fetches them its own way (DownloadKit, URLSession).
public enum SteamStore {
    private static let assetBaseURL = URL(string: "https://shared.akamai.steamstatic.com/store_item_assets/")

    /// `appdetails` for one game, in Steam's language name ("english", "french").
    public static func detailsURL(appID: String, language: String = "english") -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "store.steampowered.com"
        components.path = "/api/appdetails"
        components.queryItems = [URLQueryItem(name: "appids", value: appID), URLQueryItem(name: "l", value: language)]
        return components.url ?? URL(filePath: "/")
    }

    /// `GetItems` with the assets: the library pictures, whose file names are content hashes
    /// for newer games, so they can't be guessed. The request is built as JSON, so any text in
    /// the ID, language or country stays one value; an ID that isn't a number is sent as text,
    /// which the store answers with no item.
    public static func assetsURL(appID: String, language: String = "english", country: String = "US") -> URL {
        assetsURL(appIDs: [appID], language: language, country: country)
    }

    /// Batched `GetItems` for several games in one request.
    public static func assetsURL(appIDs: [String], language: String = "english", country: String = "US") -> URL {
        let ids: [[String: Any]] = appIDs.map { raw in
            let id = raw.trimmingCharacters(in: .whitespaces)
            return ["appid": UInt32(id).map { $0 as Any } ?? id]
        }
        let object: [String: Any] = [
            "ids": ids,
            "context": ["language": language, "country_code": country],
            "data_request": ["include_assets": true],
        ]
        // Strings, numbers and booleans in dictionaries and arrays always serialize.
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        let request = String(decoding: data, as: UTF8.self)
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.steampowered.com"
        components.path = "/IStoreBrowseService/GetItems/v1"
        components.queryItems = [URLQueryItem(name: "input_json", value: request)]
        return components.url ?? URL(filePath: "/")
    }

    /// Older games' portrait cover at its fixed address; check it exists (a HEAD request) first.
    public static func classicCoverURL(appID: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "shared.steamstatic.com"
        components.percentEncodedPath = "/store_item_assets/steam/apps/\(SteamLink.sanitizedSegment(appID))/library_600x900_2x.jpg"
        return components.url ?? URL(filePath: "/")
    }

    /// Older games' logo at its fixed address; a miss downloads nothing.
    public static func classicLogoURL(appID: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "cdn.cloudflare.steamstatic.com"
        components.percentEncodedPath = "/steam/apps/\(SteamLink.sanitizedSegment(appID))/logo.png"
        return components.url ?? URL(filePath: "/")
    }

    /// Steam's name for a language ("french") from a language code ("fr", "fr-CA"); "english" for
    /// one it doesn't have. Traditional Chinese for zh-Hant, Taiwan, Hong Kong and Macao; Latin
    /// American Spanish (`latam`) for es-419 and the Americas; Brazilian Portuguese for pt-BR.
    public static func language(for code: String) -> String {
        let parts = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        let base = parts.first ?? ""
        let script = parts.dropFirst().first { $0.count == 4 }
        let region = parts.dropFirst().first { $0.count == 2 || ($0.count == 3 && $0.allSatisfy(\.isNumber)) }
        switch base {
        case "zh":
            if let script { return script == "hant" ? "tchinese" : "schinese" }
            return ["tw", "hk", "mo"].contains(region ?? "") ? "tchinese" : "schinese"
        case "pt" where region == "br":
            return "brazilian"
        case "es" where region.map(latinAmerica.contains) == true:
            return "latam"
        default:
            return languages[base] ?? "english"
        }
    }

    /// Regions whose Spanish Steam calls `latam`: Latin America (419) and the Spanish-speaking Americas.
    static let latinAmerica: Set<String> = [
        "419", "mx", "ar", "bo", "cl", "co", "cr", "cu", "do", "ec", "gt", "hn", "ni", "pa", "pe", "pr", "py",
        "sv", "us", "uy", "ve",
    ]

    static let languages = [
        "en": "english", "fr": "french", "de": "german", "es": "spanish", "it": "italian", "ja": "japanese",
        "pt": "portuguese", "nl": "dutch", "pl": "polish", "ru": "russian", "ko": "koreana", "sv": "swedish",
        "da": "danish", "fi": "finnish", "no": "norwegian", "nb": "norwegian", "tr": "turkish", "uk": "ukrainian",
        "cs": "czech", "hu": "hungarian", "el": "greek", "ro": "romanian", "th": "thai", "vi": "vietnamese",
        "bg": "bulgarian", "ar": "arabic", "id": "indonesian",
    ]

    // MARK: - Answers

    /// A game's details from `appdetails`, as the store gives them: the description is the
    /// store's text, which can hold HTML tags and entities.
    public struct Details: Sendable, Equatable {
        public var name: String?
        public var shortDescription: String?
        public var developers: [String] = []
        public var publishers: [String] = []
        public var genres: [String] = []
        /// The date as the store writes it ("16 Jul, 2026", "Coming soon").
        public var releaseText: String?
        public var comingSoon = false
        /// The wide header picture.
        public var headerImage: URL?
        public var screenshots: [URL] = []
        /// HLS playlists of the trailers, the highlighted ones first.
        public var trailers: [URL] = []
        /// Steam's category numbers (2 single-player, 1 multi-player, 9 co-op…).
        public var categoryIDs: Set<Int> = []
        public var metacriticScore: Int?
        /// Platforms the store sells it for: "mac", "windows", "linux".
        public var platforms: Set<String> = []

        public init() {}

        /// The release date, when `releaseText` is one (`SteamStore.releaseDate`).
        public var releaseDate: Date? { releaseText.flatMap(SteamStore.releaseDate) }

        /// The store sells a macOS version; nil when it didn't say.
        public var hasMacVersion: Bool? { platforms.isEmpty ? nil : platforms.contains("mac") }
    }

    /// `appdetails`' answer for `appID`; nil when the store has no page for it (`success` false).
    public static func details(from data: Data, appID: String) -> Details? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root[appID] as? [String: Any], entry["success"] as? Bool == true,
              let game = entry["data"] as? [String: Any] else { return nil }
        func strings(_ key: String) -> [String] {
            (game[key] as? [String] ?? []).filter { !$0.isEmpty }
        }
        var details = Details()
        details.name = game["name"] as? String
        details.shortDescription = (game["short_description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        details.developers = strings("developers")
        details.publishers = strings("publishers")
        details.genres = (game["genres"] as? [[String: Any]] ?? []).compactMap { $0["description"] as? String }
        let release = game["release_date"] as? [String: Any]
        details.releaseText = (release?["date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        details.comingSoon = release?["coming_soon"] as? Bool ?? false
        details.headerImage = (game["header_image"] as? String).flatMap(URL.init(string:))
        details.screenshots = (game["screenshots"] as? [[String: Any]] ?? []).compactMap { ($0["path_full"] as? String).flatMap(URL.init(string:)) }
        let movies = game["movies"] as? [[String: Any]] ?? []
        let ordered = movies.filter { $0["highlight"] as? Bool == true } + movies.filter { $0["highlight"] as? Bool != true }
        details.trailers = ordered.compactMap(Self.trailerURL(from:))
        details.categoryIDs = Set((game["categories"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? Int })
        details.metacriticScore = (game["metacritic"] as? [String: Any])?["score"] as? Int
        if let platforms = game["platforms"] as? [String: Any] {
            details.platforms = Set(platforms.compactMap { $0.value as? Bool == true ? $0.key : nil })
        }
        return details
    }

    private static func trailerURL(from movie: [String: Any]) -> URL? {
        if let hls = movie["hls_h264"] as? String, !hls.isEmpty, let url = URL(string: hls) {
            return url
        }
        for key in ["mp4", "webm"] {
            if let direct = movie[key] as? String, !direct.isEmpty, let url = URL(string: direct) {
                return url
            }
            if let variants = movie[key] as? [String: Any] {
                for quality in ["max", "1080", "720", "480"] {
                    if let raw = variants[quality] as? String, !raw.isEmpty, let url = URL(string: raw) {
                        return url
                    }
                }
                for quality in variants.keys.sorted() {
                    if let raw = variants[quality] as? String, !raw.isEmpty, let url = URL(string: raw) {
                        return url
                    }
                }
            }
        }
        return nil
    }

    /// The library pictures in `GetItems`' answer: the portrait cover, the wide hero picture
    /// and the logo, twice the size when there is one.
    public struct Assets: Sendable, Equatable {
        public var cover: URL?
        public var hero: URL?
        public var logo: URL?
        public var header: URL?

        public init(cover: URL? = nil, hero: URL? = nil, logo: URL? = nil, header: URL? = nil) {
            self.cover = cover
            self.hero = hero
            self.logo = logo
            self.header = header
        }
    }

    /// `GetItems`' asset file names, put into its URL format.
    public static func assets(from data: Data) -> Assets {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let item = ((root["response"] as? [String: Any])?["store_items"] as? [[String: Any]])?.first,
              let assets = item["assets"] as? [String: Any] else { return Assets() }
        return parseAssets(assets)
    }

    /// Batched `GetItems`' assets keyed by app ID.
    public static func assetsByAppID(from data: Data) -> [String: Assets] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = (root["response"] as? [String: Any])?["store_items"] as? [[String: Any]] else { return [:] }
        var result: [String: Assets] = [:]
        for item in items {
            guard let id = itemAppID(item),
                  let assets = item["assets"] as? [String: Any] else { continue }
            result[id] = parseAssets(assets)
        }
        return result
    }

    private static func itemAppID(_ item: [String: Any]) -> String? {
        if let raw = item["appid"] as? String, !raw.isEmpty { return raw }
        if let number = item["appid"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return String(number.uint64Value)
        }
        return nil
    }

    private static func parseAssets(_ assets: [String: Any]) -> Assets {
        guard let format = assets["asset_url_format"] as? String, !format.isEmpty else { return Assets() }
        func url(_ keys: String...) -> URL? {
            for key in keys {
                guard let name = assets[key] as? String, !name.isEmpty else { continue }
                let filled = format.replacingOccurrences(of: "${FILENAME}", with: name)
                if filled.hasPrefix("https://") || filled.hasPrefix("http://") {
                    return URL(string: filled)
                }
                return URL(string: filled, relativeTo: assetBaseURL)?.absoluteURL
            }
            return nil
        }
        return Assets(cover: url("library_capsule_2x", "library_capsule"), hero: url("library_hero_2x", "library_hero"),
                      logo: url("library_logo_2x", "library_logo"), header: url("header"))
    }

    /// A date as the store writes it for its English page ("16 Jul, 2026", "Jul 16, 2026",
    /// "16 July, 2026"), French page ("16 juil. 2026", "16 juillet 2026"), or ISO ("2026-07-16");
    /// nil for just a year, "Coming soon" or "Q3 2026".
    /// Safe from any thread; the formatters are made once.
    public static func releaseDate(_ text: String) -> Date? {
        releaseDateFormatters.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    private static let releaseDateFormatters = ReleaseDateFormatters()
}

/// The store's English, ISO and French date formats, made once (a DateFormatter is slow to make)
/// and used under a lock, so `releaseDate` can be called from any thread.
private final class ReleaseDateFormatters: @unchecked Sendable {
    private let lock = NSLock()
    private let formatters: [DateFormatter] = {
        let utc = TimeZone(identifier: "UTC")
        func make(_ format: String, locale: String) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: locale)
            formatter.timeZone = utc
            formatter.dateFormat = format
            return formatter
        }
        let english = ["d MMM, yyyy", "MMM d, yyyy", "d MMMM, yyyy", "MMMM d, yyyy"].map { make($0, locale: "en_US_POSIX") }
        let iso = [make("yyyy-MM-dd", locale: "en_US_POSIX")]
        let french = ["d MMM yyyy", "d MMM, yyyy", "d MMMM yyyy", "d MMMM, yyyy"].map { make($0, locale: "fr_FR") }
        return english + iso + french
    }()
    private let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private let iso8601Fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    func date(from text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        return lock.withLock {
            if let match = formatters.lazy.compactMap({ $0.date(from: text) }).first {
                return match
            }
            return iso8601.date(from: text) ?? iso8601Fractional.date(from: text)
        }
    }
}
