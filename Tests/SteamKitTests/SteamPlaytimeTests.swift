import Foundation
import Testing
@testable import SteamKit

struct SteamPlaytimeTests {
    let second = "76561198000000002"

    @Test func readsMinutesAndTheLastDayPlayed() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        #expect(fake.steam.playtimes().isEmpty)
        try fake.fixture.signIn()
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        try fake.fixture.setPlaytime(appID: "367520", minutes: 3_000, lastPlayed: day)
        try fake.fixture.setPlaytime(appID: "413150", minutes: 0, lastPlayed: Date(timeIntervalSince1970: 86_400)) // never played
        let plays = fake.steam.playtimes()
        #expect(plays == ["367520": SteamPlaytime(minutes: 3_000, lastPlayed: day)])
        #expect(plays["367520"]?.seconds == 180_000.0)
    }

    @Test func readsTwoWeekPlaytime() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        try fake.fixture.setPlaytime(appID: "367520", minutes: 3_000, lastPlayed: day, playtimeTwoWeeks: 120)
        try fake.fixture.setPlaytime(appID: "413150", minutes: 45, lastPlayed: day, steamID: second)
        try fake.fixture.setPlaytime(appID: "413150", minutes: 20, lastPlayed: day, playtimeTwoWeeks: 15)
        // Unlisted user fallback merges Playtime2wks across accounts.
        #expect(fake.steam.playtimes()["367520"] == SteamPlaytime(minutes: 3_000, lastPlayed: day, playtimeTwoWeeks: 120))
        #expect(fake.steam.playtimes()["413150"] == SteamPlaytime(minutes: 45, lastPlayed: day, playtimeTwoWeeks: 15))
        try fake.fixture.signIn()
        #expect(fake.steam.playtimes()["367520"]?.playtimeTwoWeeks == 120)
        #expect(fake.steam.playtimes()["413150"]?.playtimeTwoWeeks == 15)
    }

    @Test func theAccountSignedInLastCountsNotTheOthers() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.signIn()
        try fake.fixture.setPlaytime(appID: "7", minutes: 5)
        try fake.fixture.setPlaytime(appID: "7", minutes: 90, steamID: second)
        #expect(fake.steam.playtimes()["7"]?.minutes == 5)
        try fake.fixture.signIn(steamID: second)
        #expect(fake.steam.playtimes()["7"]?.minutes == 90)
        let first = try #require(SteamUser(id: "76561198000000001").accountID)
        #expect(fake.steam.playtimes(accountID: first)["7"]?.minutes == 5)
    }

    @Test func withoutAKnownAccountTheMostPlayedCounts() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        let old = Date(timeIntervalSince1970: 1_600_000_000), new = Date(timeIntervalSince1970: 1_700_000_000)
        try fake.fixture.setPlaytime(appID: "7", minutes: 90, lastPlayed: old)
        try fake.fixture.setPlaytime(appID: "7", minutes: 5, lastPlayed: new, steamID: second)
        #expect(fake.steam.playtimes() == ["7": SteamPlaytime(minutes: 90, lastPlayed: new)])
    }

    @Test func aBrokenFileGivesNothing() throws {
        let fake = try FakeSteam()
        defer { fake.scratch.clean() }
        try fake.fixture.signIn()
        try fake.scratch.write("Steam/userdata/39734273/config/localconfig.vdf", "\"UserLocalConfigStore\" { \"Software\" {")
        #expect(fake.steam.playtimes().isEmpty)
    }
}
