import Foundation
import Testing
@testable import ErdyTV

@Suite("M3UParser & Channel Tests")
struct M3UParserTests {
    @Test("Parses double-quoted, single-quoted, and uncategorized entries with CRLF")
    func parsesM3UAttributesAndLineEndings() {
        let sample = """
        #EXTM3U\r
        #EXTINF:-1 tvg-logo="https://example.com/cnn.png" group-title="News",CNN HD\r
        https://streams.example.com/cnn.m3u8\r
        \r
        #EXTINF:-1 tvg-logo='https://example.com/sport.png' group-title='Sports',Sport 1\r
        https://streams.example.com/sport1.ts\r
        #EXTINF:-1,Local Channel\r
        https://streams.example.com/local.m3u8
        """

        let categories = M3UParser.parse(content: sample)

        #expect(categories.map(\.name) == ["News", "Sports", "Uncategorized"])

        let newsChannel = categories[0].channels.first
        #expect(newsChannel?.name == "CNN HD")
        #expect(newsChannel?.logoURL?.absoluteString == "https://example.com/cnn.png")
        #expect(newsChannel?.streamURL.absoluteString == "https://streams.example.com/cnn.m3u8")
        #expect(newsChannel?.isLive == true)

        let sportsChannel = categories[1].channels.first
        #expect(sportsChannel?.name == "Sport 1")
        #expect(sportsChannel?.logoURL?.absoluteString == "https://example.com/sport.png")

        let uncategorized = categories[2].channels.first
        #expect(uncategorized?.name == "Local Channel")
        #expect(uncategorized?.logoURL == nil)
    }

    @Test("Distinguishes live channels from VOD extensions and episode titles")
    func channelIsLiveClassification() throws {
        let liveURL = try #require(URL(string: "https://streams.example.com/live/123.m3u8"))
        let mp4URL = try #require(URL(string: "https://streams.example.com/movie/avatar.mp4"))
        let mkvURL = try #require(URL(string: "https://streams.example.com/movie/film.MKV"))

        let liveChannel = Channel(name: "ESPN HD", logoURL: nil, streamURL: liveURL, group: "Sports")
        let movieByExt = Channel(name: "Avatar (2009)", logoURL: nil, streamURL: mp4URL, group: "Movies")
        let mkvByExt = Channel(name: "Inception", logoURL: nil, streamURL: mkvURL, group: "Movies")
        let seriesEpisode = Channel(name: "Breaking Bad S01E01", logoURL: nil, streamURL: liveURL, group: "Series")
        let numberedEpisode = Channel(name: "Mini Series E04", logoURL: nil, streamURL: liveURL, group: "Series")
        let seasonNamed = Channel(name: "Planet Earth Season 2", logoURL: nil, streamURL: liveURL, group: "Docs")

        #expect(liveChannel.isLive == true)
        #expect(movieByExt.isLive == false)
        #expect(mkvByExt.isLive == false)
        #expect(seriesEpisode.isLive == false)
        #expect(numberedEpisode.isLive == false)
        #expect(seasonNamed.isLive == false)
    }
}

@Suite("ChannelGrouper Tests")
struct ChannelGrouperTests {
    @Test("Leaves categories with fewer than 3 channels ungrouped")
    func smallListRemainsFlat() throws {
        let url = try #require(URL(string: "https://streams.example.com/1.m3u8"))
        let channels = [
            Channel(name: "Show S01E01", logoURL: nil, streamURL: url, group: "Series"),
            Channel(name: "Show S01E02", logoURL: nil, streamURL: url, group: "Series")
        ]

        let grouped = ChannelGrouper.groupChannels(channels)
        #expect(grouped.count == 2)
        #expect(grouped.allSatisfy {
            if case .channel = $0 { return true }
            return false
        })
    }

    @Test("Groups series episodes into normalized season subfolders with precomputed counts")
    func groupsSeriesAndSeasons() throws {
        let url = try #require(URL(string: "https://streams.example.com/ep.mkv"))
        let channels = [
            Channel(name: "Dark S02E01", logoURL: nil, streamURL: url, group: "Series"),
            Channel(name: "Dark S01E01", logoURL: nil, streamURL: url, group: "Series"),
            Channel(name: "Dark S01E02", logoURL: nil, streamURL: url, group: "Series"),
            Channel(name: "Standalone Movie", logoURL: nil, streamURL: url, group: "Series")
        ]

        let items = ChannelGrouper.groupChannels(channels)
        #expect(items.count == 2)

        guard case .group(_, let groupName, let seasonItems, let totalCount) = items[0] else {
            Issue.record("Expected first item to be the 'Dark' series group")
            return
        }

        #expect(groupName == "Dark")
        #expect(totalCount == 3)
        #expect(seasonItems.count == 2)

        if case .group(_, let season1Name, _, let season1Count) = seasonItems[0],
           case .group(_, let season2Name, _, let season2Count) = seasonItems[1] {
            #expect(season1Name == "Season 1")
            #expect(season1Count == 2)
            #expect(season2Name == "Season 2")
            #expect(season2Count == 1)
        } else {
            Issue.record("Expected Season 1 and Season 2 subgroups")
        }
    }
}

@Suite("PlaylistManager Tests")
@MainActor
struct PlaylistManagerTests {
    @Test("Loads playlist asynchronously, blocks and unblocks in memory, and reorders categories")
    func blockUnblockAndReorderInMemory() async throws {
        let suiteName = "ErdyTVTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let m3uContent = """
        #EXTM3U
        #EXTINF:-1 group-title="News",News One
        https://streams.example.com/news1.m3u8
        #EXTINF:-1 group-title="Sports",Sports One
        https://streams.example.com/sports1.m3u8
        #EXTINF:-1 group-title="Movies",Movie One
        https://streams.example.com/movie1.mp4
        """

        let tempFileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test_\(UUID().uuidString).m3u")
        try m3uContent.write(to: tempFileURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempFileURL) }

        let manager = PlaylistManager(userDefaults: defaults)
        manager.savedURL = tempFileURL
        await manager.reloadPlaylist()

        #expect(manager.errorMessage == nil)
        #expect(manager.categories.map(\.name) == ["Movies", "News", "Sports"])

        // Move "Sports" (index 2) to top (index 0)
        manager.moveCategory(from: IndexSet(integer: 2), to: 0)
        #expect(manager.categories.map(\.name) == ["Sports", "Movies", "News"])

        // Delete the temporary file to prove unblock restores from memory without hitting disk/network
        try FileManager.default.removeItem(at: tempFileURL)

        let newsChannel = try #require(manager.categories.first(where: { $0.name == "News" })?.channels.first)
        manager.blockChannel(newsChannel)

        #expect(manager.categories.map(\.name) == ["Sports", "Movies"])
        #expect(manager.blockedChannels.first?.name == "News One")
        #expect(manager.blockedChannels.first?.url == "https://streams.example.com/news1.m3u8")

        // Unblock restores "News" in memory in its saved order without reloading the deleted file
        manager.unblockChannel(url: newsChannel.streamURL.absoluteString)
        #expect(manager.categories.map(\.name) == ["Sports", "Movies", "News"])
        #expect(manager.blockedChannels.isEmpty)
    }
}
