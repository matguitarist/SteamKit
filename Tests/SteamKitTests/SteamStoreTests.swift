import Foundation
import Testing
@testable import SteamKit

struct SteamStoreTests {
    @Test func readsAppDetails() throws {
        let json = """
        {"3808690":{"success":true,"data":{
          "name":"Spore Thing",
          "short_description":"You are a disease. Infect &amp;amp; evolve.",
          "developers":["Aberrant Labs"],"publishers":["Slug Disco",""],
          "genres":[{"id":"1","description":"Action"},{"id":"23","description":"Indie"}],
          "release_date":{"coming_soon":false,"date":"16 Jul, 2026"},
          "header_image":"https://example.com/header.jpg",
          "platforms":{"windows":true,"mac":true,"linux":false},
          "categories":[{"id":2,"description":"Single-player"},{"id":39,"description":"Shared/Split Screen Co-op"}],
          "metacritic":{"score":89},
          "screenshots":[{"id":0,"path_full":"https://example.com/ss1.jpg"},{"id":1,"path_full":"https://example.com/ss2.jpg"}],
          "movies":[{"id":1,"hls_h264":"https://example.com/1/master.m3u8"},
                    {"id":2,"hls_h264":"https://example.com/2/master.m3u8","highlight":true}]
        }}}
        """
        let details = try #require(SteamStore.details(from: Data(json.utf8), appID: "3808690"))
        #expect(details.name == "Spore Thing")
        // The store's own text: the app turns HTML and entities into plain text.
        #expect(details.shortDescription == "You are a disease. Infect &amp;amp; evolve.")
        #expect(details.developers == ["Aberrant Labs"])
        #expect(details.publishers == ["Slug Disco"])
        #expect(details.genres == ["Action", "Indie"])
        #expect(details.releaseText == "16 Jul, 2026" && !details.comingSoon)
        #expect(details.headerImage?.absoluteString == "https://example.com/header.jpg")
        #expect(details.screenshots.count == 2)
        // The highlighted trailer first.
        #expect(details.trailers.map(\.absoluteString) == ["https://example.com/2/master.m3u8", "https://example.com/1/master.m3u8"])
        #expect(details.categoryIDs == [2, 39])
        #expect(details.metacriticScore == 89)
        #expect(details.platforms == ["windows", "mac"])
        #expect(details.hasMacVersion == true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = try #require(details.releaseDate)
        #expect(calendar.dateComponents([.year, .month, .day], from: date) == DateComponents(year: 2026, month: 7, day: 16))
    }

    @Test func failedOrOtherDetailsGiveNothing() {
        #expect(SteamStore.details(from: Data(#"{"1":{"success":false}}"#.utf8), appID: "1") == nil)
        #expect(SteamStore.details(from: Data(#"{"2":{"success":true,"data":{}}}"#.utf8), appID: "1") == nil)
        #expect(SteamStore.details(from: Data("not json".utf8), appID: "1") == nil)
        #expect(SteamStore.details(from: Data(#"{"1":{"success":true,"data":{}}}"#.utf8), appID: "1")?.hasMacVersion == nil)
    }

    @Test func buildsAssetURLsFromTheirFormat() {
        let json = """
        {"response":{"store_items":[{"assets":{
          "asset_url_format":"steam/apps/3808690/${FILENAME}?t=1",
          "library_capsule":"aa/library_capsule.jpg","library_capsule_2x":"bb/library_capsule_2x.jpg",
          "library_hero":"cc/library_hero.jpg","header":"header.jpg"
        }}]}}
        """
        let assets = SteamStore.assets(from: Data(json.utf8))
        let base = "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/3808690/"
        #expect(assets.cover?.absoluteString == base + "bb/library_capsule_2x.jpg?t=1")
        #expect(assets.hero?.absoluteString == base + "cc/library_hero.jpg?t=1")
        #expect(assets.header?.absoluteString == base + "header.jpg?t=1")
        #expect(assets.logo == nil)
        #expect(SteamStore.assets(from: Data("{}".utf8)) == SteamStore.Assets())
    }

    @Test func handlesSlashAndAbsoluteAssetURLFormatsAndBatching() {
        let slashJSON = """
        {"response":{"store_items":[{"appid":10,"assets":{
          "asset_url_format":"/store_item_assets/steam/apps/10/${FILENAME}?t=2",
          "library_capsule":"cap.jpg"
        }}]}}
        """
        #expect(SteamStore.assets(from: Data(slashJSON.utf8)).cover?.absoluteString
            == "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/10/cap.jpg?t=2")

        let absoluteJSON = """
        {"response":{"store_items":[
          {"appid":10,"assets":{
            "asset_url_format":"https://cdn.example.com/custom/10/${FILENAME}",
            "library_capsule_2x":"cap2x.jpg","library_logo":"logo.png"
          }},
          {"appid":20,"assets":{
            "asset_url_format":"steam/apps/20/${FILENAME}",
            "header":"header.jpg"
          }}
        ]}}
        """
        let batch = SteamStore.assetsByAppID(from: Data(absoluteJSON.utf8))
        #expect(batch["10"]?.cover?.absoluteString == "https://cdn.example.com/custom/10/cap2x.jpg")
        #expect(batch["10"]?.logo?.absoluteString == "https://cdn.example.com/custom/10/logo.png")
        #expect(batch["20"]?.header?.absoluteString == "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/20/header.jpg")
    }

    @Test func extractsMP4AndWebmTrailerFallbacks() throws {
        let json = """
        {"99":{"success":true,"data":{
          "name":"Trailers",
          "movies":[
            {"id":1,"webm":{"480":"https://example.com/1_480.webm","max":"https://example.com/1_max.webm"}},
            {"id":2,"mp4":{"480":"https://example.com/2_480.mp4","max":"https://example.com/2_max.mp4"},"highlight":true},
            {"id":3,"hls_h264":"https://example.com/3.m3u8","mp4":{"max":"https://example.com/3_max.mp4"}}
          ]
        }}}
        """
        let details = try #require(SteamStore.details(from: Data(json.utf8), appID: "99"))
        #expect(details.trailers.map(\.absoluteString) == [
            "https://example.com/2_max.mp4",
            "https://example.com/1_max.webm",
            "https://example.com/3.m3u8",
        ])
    }

    @Test func requestURLs() {
        #expect(SteamStore.detailsURL(appID: "367520", language: "french").query()?.contains("l=french") == true)
        #expect(SteamStore.detailsURL(appID: "367520").query()?.contains("appids=367520") == true)
        let assets = SteamStore.assetsURL(appID: "367520").absoluteString
        #expect(assets.hasPrefix("https://api.steampowered.com/IStoreBrowseService/GetItems/v1?input_json="))
        #expect(assets.removingPercentEncoding?.contains(#""appid":367520"#) == true)
        let batched = SteamStore.assetsURL(appIDs: ["367520", "413150"]).absoluteString.removingPercentEncoding ?? ""
        #expect(batched.contains(#""appid":367520"#) && batched.contains(#""appid":413150"#))
        #expect(SteamStore.classicCoverURL(appID: "1").absoluteString.hasSuffix("/steam/apps/1/library_600x900_2x.jpg"))
        #expect(SteamStore.classicLogoURL(appID: "1").absoluteString.hasSuffix("/steam/apps/1/logo.png"))
        // Invalid characters in appID never crash.
        #expect(SteamStore.classicCoverURL(appID: "my game\n/..").absoluteString.contains("my%20game%0A%2F.."))
        #expect(SteamStore.classicLogoURL(appID: "my game").absoluteString.contains("my%20game"))
    }

    @Test func assetsRequestIsValidJSONWhateverTheInput() throws {
        func request(_ url: URL) throws -> [String: Any] {
            let json = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "input_json" }?.value
            let text = try #require(json)
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
            return try #require(object as? [String: Any])
        }
        let plain = try request(SteamStore.assetsURL(appID: " 367520 ", language: "french", country: "CA"))
        #expect((plain["ids"] as? [[String: Any]])?.first?["appid"] as? Int == 367520)
        #expect((plain["context"] as? [String: Any])?["language"] as? String == "french")
        #expect((plain["context"] as? [String: Any])?["country_code"] as? String == "CA")
        // An ID or language with JSON in it stays one value and adds nothing to the request.
        let hostile = try request(SteamStore.assetsURL(appID: #"1}],"x":{"y":[{"appid":2"#, language: #"en","country_code":"ZZ"#))
        #expect((hostile["ids"] as? [[String: Any]])?.count == 1)
        #expect(hostile["x"] == nil)
        #expect((hostile["context"] as? [String: Any])?["country_code"] as? String == "US")
        #expect((hostile["context"] as? [String: Any])?["language"] as? String == #"en","country_code":"ZZ"#)
    }

    @Test func languages() {
        #expect(SteamStore.language(for: "fr") == "french")
        #expect(SteamStore.language(for: "fr-CA") == "french")
        #expect(SteamStore.language(for: "en") == "english")
        #expect(SteamStore.language(for: "pt-BR") == "brazilian")
        #expect(SteamStore.language(for: "zh-Hant") == "tchinese")
        #expect(SteamStore.language(for: "zh-Hans") == "schinese")
        #expect(SteamStore.language(for: "xx") == "english")
    }

    @Test func regionalChineseSpanishArabicAndIndonesian() {
        #expect(SteamStore.language(for: "zh-HK") == "tchinese")
        #expect(SteamStore.language(for: "zh_MO") == "tchinese")
        #expect(SteamStore.language(for: "zh-Hant-HK") == "tchinese")
        #expect(SteamStore.language(for: "zh-Hans-HK") == "schinese")
        #expect(SteamStore.language(for: "zh-CN") == "schinese")
        #expect(SteamStore.language(for: "es-419") == "latam")
        #expect(SteamStore.language(for: "es-MX") == "latam")
        #expect(SteamStore.language(for: "es_AR") == "latam")
        #expect(SteamStore.language(for: "es-ES") == "spanish")
        #expect(SteamStore.language(for: "es") == "spanish")
        #expect(SteamStore.language(for: "ar") == "arabic")
        #expect(SteamStore.language(for: "ar-SA") == "arabic")
        #expect(SteamStore.language(for: "id") == "indonesian")
        #expect(SteamStore.language(for: "id-ID") == "indonesian")
    }

    @Test func readsTheSameDateFromManyThreadsAtOnce() async {
        let expected = Date(timeIntervalSince1970: 1_487_894_400) // 24 Feb 2017, UTC
        let texts = ["Feb 24, 2017", "24 Feb, 2017", "24 February, 2017", "February 24, 2017", " Feb 24, 2017 "]
        let results = await withTaskGroup(of: [Date?].self) { group in
            for _ in 0..<64 { group.addTask { texts.map(SteamStore.releaseDate) } }
            var all: [[Date?]] = []
            for await result in group { all.append(result) }
            return all
        }
        #expect(results.count == 64)
        #expect(results.allSatisfy { $0 == Array(repeating: expected, count: texts.count) })
        #expect(SteamStore.releaseDate("Coming soon") == nil)
    }

    @Test func readsBothDateOrders() {
        #expect(SteamStore.releaseDate("Feb 24, 2017") != nil)
        #expect(SteamStore.releaseDate("24 Feb, 2017") != nil)
        #expect(SteamStore.releaseDate("24 February, 2017") != nil)
        #expect(SteamStore.releaseDate("2017-02-24") == Date(timeIntervalSince1970: 1_487_894_400))
        #expect(SteamStore.releaseDate("2017-02-24T00:00:00Z") == Date(timeIntervalSince1970: 1_487_894_400))
        #expect(SteamStore.releaseDate("24 févr. 2017") == Date(timeIntervalSince1970: 1_487_894_400))
        #expect(SteamStore.releaseDate("24 février 2017") == Date(timeIntervalSince1970: 1_487_894_400))
        #expect(SteamStore.releaseDate("Coming soon") == nil)
        #expect(SteamStore.releaseDate("2017") == nil)
    }
}
