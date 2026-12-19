import Foundation
import Observation
import SwiftUI

nonisolated struct BlockedChannel: Codable, Hashable, Identifiable, Sendable {
    var id: String { url }
    let name: String
    let url: String
}

@MainActor
@Observable
final class PlaylistManager {
    var categories: [Category] = []
    var visibleCategories: Set<String> = []
    var categoryOrder: [String] = []
    var isLoading = false
    var errorMessage: String?

    private(set) var blockedChannels: [BlockedChannel] = []
    private(set) var blockedURLs: Set<String> = []

    var savedURL: URL? {
        didSet {
            userDefaults.set(savedURL?.absoluteString, forKey: kPlaylistURLKey)
        }
    }

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private var allParsedCategories: [Category] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    @ObservationIgnored private let kPlaylistURLKey = "iptv_playlist_url"
    @ObservationIgnored private let kVisibleCategoriesKey = "visible_categories"
    @ObservationIgnored private let kCategoryOrderKey = "category_order"
    @ObservationIgnored private let kBlockedURLsKey = "blocked_urls"
    @ObservationIgnored private let kBlockedChannelsKey = "blocked_channels_v2"

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if let string = userDefaults.string(forKey: kPlaylistURLKey) {
            self.savedURL = URL(string: string)
        } else {
            self.savedURL = nil
        }
        loadVisibleCategories()
        loadCategoryOrder()
        loadBlockedChannels()
    }

    func loadPlaylist() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.reloadPlaylist()
        }
    }

    func reloadPlaylist() async {
        guard let url = savedURL else { return }

        isLoading = true
        errorMessage = nil

        do {
            let (data, response) = try await URLSession.shared.data(from: url)

            if let httpResponse = response as? HTTPURLResponse,
               !(200...299).contains(httpResponse.statusCode) {
                isLoading = false
                errorMessage = "Server returned status code \(httpResponse.statusCode)"
                return
            }

            try Task.checkCancellation()

            let currentBlockedURLs = blockedURLs

            let result = try await Task.detached(priority: .userInitiated) { () -> (parsed: [Category], processed: [Category]) in
                guard let content = String(data: data, encoding: .utf8)
                        ?? String(data: data, encoding: .isoLatin1) else {
                    throw URLError(.cannotDecodeContentData)
                }

                try Task.checkCancellation()
                let parsed = M3UParser.parse(content: content)

                try Task.checkCancellation()
                let processed = Self.buildProcessedCategories(
                    from: parsed,
                    blockedURLs: currentBlockedURLs
                )
                return (parsed, processed)
            }.value

            try Task.checkCancellation()

            allParsedCategories = result.parsed
            backfillBlockedChannelNames(from: result.parsed)
            categories = result.processed
            applyOrder()

            if visibleCategories.isEmpty {
                visibleCategories = Set(categories.map(\.name))
                saveVisibleCategories()
            }

            if categoryOrder.isEmpty {
                categoryOrder = categories.map(\.name)
                saveCategoryOrder()
            } else {
                let existing = Set(categoryOrder)
                let newNames = categories.map(\.name).filter { !existing.contains($0) }
                if !newNames.isEmpty {
                    categoryOrder.append(contentsOf: newNames)
                    saveCategoryOrder()
                }
            }

            isLoading = false
        } catch is CancellationError {
            // Cancelled by a newer load request
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    nonisolated private static func buildProcessedCategories(
        from categories: [Category],
        blockedURLs: Set<String>
    ) -> [Category] {
        categories.compactMap { category in
            let filteredChannels = blockedURLs.isEmpty
                ? category.channels
                : category.channels.filter { !blockedURLs.contains($0.streamURL.absoluteString) }
            guard !filteredChannels.isEmpty else { return nil }

            let grouped = ChannelGrouper.groupChannels(filteredChannels)
            return Category(
                id: category.id,
                name: category.name,
                channels: filteredChannels,
                groupedChannels: grouped
            )
        }
    }

    func blockChannel(_ channel: Channel) {
        let urlString = channel.streamURL.absoluteString
        if blockedURLs.insert(urlString).inserted {
            blockedChannels.append(BlockedChannel(name: channel.name, url: urlString))
            saveBlockedChannels()
        }

        // Update only affected categories in memory while preserving cached groups on untouched categories
        categories = categories.compactMap { category in
            guard category.channels.contains(where: { $0.streamURL.absoluteString == urlString }) else {
                return category
            }
            let filteredChannels = category.channels.filter { $0.streamURL.absoluteString != urlString }
            guard !filteredChannels.isEmpty else { return nil }
            let grouped = ChannelGrouper.groupChannels(filteredChannels)
            return Category(
                id: category.id,
                name: category.name,
                channels: filteredChannels,
                groupedChannels: grouped
            )
        }
    }

    func unblockChannel(url: String) {
        guard blockedURLs.remove(url) != nil else { return }
        blockedChannels.removeAll { $0.url == url }
        saveBlockedChannels()

        // Restore instantaneously from in-memory parsed categories without a network download
        if !allParsedCategories.isEmpty {
            categories = Self.buildProcessedCategories(
                from: allParsedCategories,
                blockedURLs: blockedURLs
            )
            applyOrder()
        } else {
            loadPlaylist()
        }
    }

    private func backfillBlockedChannelNames(from parsedCategories: [Category]) {
        guard blockedChannels.contains(where: { $0.name == $0.url }) else { return }

        var urlToName: [String: String] = [:]
        for category in parsedCategories {
            for channel in category.channels where blockedURLs.contains(channel.streamURL.absoluteString) {
                urlToName[channel.streamURL.absoluteString] = channel.name
            }
        }

        var updated = false
        blockedChannels = blockedChannels.map { item in
            if item.name == item.url, let resolvedName = urlToName[item.url] {
                updated = true
                return BlockedChannel(name: resolvedName, url: item.url)
            }
            return item
        }
        if updated {
            saveBlockedChannels()
        }
    }

    private func saveBlockedChannels() {
        if let encoded = try? JSONEncoder().encode(blockedChannels) {
            userDefaults.set(encoded, forKey: kBlockedChannelsKey)
        }
        userDefaults.set(Array(blockedURLs), forKey: kBlockedURLsKey)
    }

    private func loadBlockedChannels() {
        if let data = userDefaults.data(forKey: kBlockedChannelsKey),
           let decoded = try? JSONDecoder().decode([BlockedChannel].self, from: data) {
            blockedChannels = decoded
            blockedURLs = Set(decoded.map(\.url))
        } else if let legacyArray = userDefaults.array(forKey: kBlockedURLsKey) as? [String] {
            let uniqueURLs = Array(Set(legacyArray)).sorted()
            blockedChannels = uniqueURLs.map { BlockedChannel(name: $0, url: $0) }
            blockedURLs = Set(uniqueURLs)
        }
    }

    func applyOrder() {
        let orderLookup = Dictionary(
            categoryOrder.enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        categories.sort { cat1, cat2 in
            let index1 = orderLookup[cat1.name] ?? Int.max
            let index2 = orderLookup[cat2.name] ?? Int.max
            if index1 != index2 {
                return index1 < index2
            }
            return cat1.name.localizedStandardCompare(cat2.name) == .orderedAscending
        }
    }

    func saveVisibleCategories() {
        userDefaults.set(Array(visibleCategories), forKey: kVisibleCategoriesKey)
    }

    func loadVisibleCategories() {
        if let array = userDefaults.array(forKey: kVisibleCategoriesKey) as? [String] {
            visibleCategories = Set(array)
        }
    }

    func toggleCategoryVisibility(_ categoryName: String) {
        if visibleCategories.contains(categoryName) {
            visibleCategories.remove(categoryName)
        } else {
            visibleCategories.insert(categoryName)
        }
        saveVisibleCategories()
    }

    func saveCategoryOrder() {
        userDefaults.set(categoryOrder, forKey: kCategoryOrderKey)
    }

    func loadCategoryOrder() {
        if let array = userDefaults.array(forKey: kCategoryOrderKey) as? [String] {
            categoryOrder = array
        }
    }

    func moveCategory(from source: IndexSet, to destination: Int) {
        categoryOrder.move(fromOffsets: source, toOffset: destination)
        saveCategoryOrder()
        applyOrder()
    }

    func clearPlaylist() {
        loadTask?.cancel()
        isLoading = false
        savedURL = nil
        allParsedCategories = []
        categories = []
    }
}
