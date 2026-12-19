import Foundation

nonisolated enum ChannelItem: Identifiable, Hashable, Sendable {
    case channel(Channel)
    case group(id: String, name: String, items: [ChannelItem], channelCount: Int)

    var id: String {
        switch self {
        case .channel(let channel):
            return channel.id.uuidString
        case .group(let id, _, _, _):
            return id
        }
    }

    var name: String {
        switch self {
        case .channel(let channel):
            return channel.name
        case .group(_, let name, _, _):
            return name
        }
    }

    var totalChannelCount: Int {
        switch self {
        case .channel:
            return 1
        case .group(_, _, _, let count):
            return count
        }
    }
}

nonisolated enum ChannelGrouper {
    nonisolated(unsafe) private static let seriesSeasonPattern = /^(.*?)\s+S(\d+)/.ignoresCase()
    nonisolated(unsafe) private static let seriesEpisodePattern = /^(.*?)\s+E(\d+)/.ignoresCase()
    nonisolated(unsafe) private static let seasonPattern = /(?:S(\d+)|Season\s*(\d+))/.ignoresCase()
    private static let trimSeparators = CharacterSet(charactersIn: "-_:|")

    static func groupChannels(_ channels: [Channel], sortAscending: Bool = true) -> [ChannelItem] {
        if channels.count < 3 {
            return channels.map { .channel($0) }
        }

        let sortedChannels = channels.sorted {
            sortAscending ? ($0.name < $1.name) : ($0.name > $1.name)
        }

        var items: [ChannelItem] = []
        items.reserveCapacity(sortedChannels.count)

        var i = 0
        while i < sortedChannels.count {
            let current = sortedChannels[i]
            var seriesName = matchSeriesName(in: current.name)

            // Fallback: Common prefix logic
            if seriesName == nil && i + 1 < sortedChannels.count {
                let next = sortedChannels[i + 1]
                if let prefix = commonPrefix(current.name, next.name) {
                    let cleaned = prefix
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: trimSeparators)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        seriesName = cleaned
                    }
                }
            }

            if let groupName = seriesName, !groupName.isEmpty {
                var groupChannels: [Channel] = [current]
                var j = i + 1
                while j < sortedChannels.count {
                    let next = sortedChannels[j]
                    if next.name.hasPrefix(groupName) {
                        groupChannels.append(next)
                        j += 1
                    } else {
                        break
                    }
                }

                if groupChannels.count >= 3 {
                    let groupItems = groupSeasons(
                        groupChannels,
                        seriesName: groupName,
                        sortAscending: sortAscending
                    )
                    let totalCount = groupItems.reduce(0) { $0 + $1.totalChannelCount }
                    items.append(
                        .group(
                            id: "group_\(groupName)",
                            name: groupName,
                            items: groupItems,
                            channelCount: totalCount
                        )
                    )
                    i = j
                    continue
                }
            }

            items.append(.channel(current))
            i += 1
        }

        return items
    }

    private static func matchSeriesName(in name: String) -> String? {
        if let match = name.firstMatch(of: seriesSeasonPattern) {
            let extracted = match.1.trimmingCharacters(in: .whitespacesAndNewlines)
            if !extracted.isEmpty { return extracted }
        }
        if let match = name.firstMatch(of: seriesEpisodePattern) {
            let extracted = match.1.trimmingCharacters(in: .whitespacesAndNewlines)
            if !extracted.isEmpty { return extracted }
        }
        return nil
    }

    private static func groupSeasons(
        _ channels: [Channel],
        seriesName: String,
        sortAscending: Bool
    ) -> [ChannelItem] {
        var seasonMap: [Int: [Channel]] = [:]
        var otherChannels: [Channel] = []

        for channel in channels {
            if let match = channel.name.firstMatch(of: seasonPattern),
               let numberSubstring = match.1 ?? match.2,
               let seasonNumber = Int(numberSubstring) {
                seasonMap[seasonNumber, default: []].append(channel)
            } else {
                otherChannels.append(channel)
            }
        }

        var items: [ChannelItem] = []
        let sortedSeasonNumbers = seasonMap.keys.sorted(by: sortAscending ? (<) : (>))

        for seasonNum in sortedSeasonNumbers {
            if let seasonChannels = seasonMap[seasonNum] {
                let seasonLabel = "Season \(seasonNum)"
                let seasonId = "group_\(seriesName)_\(seasonLabel)"
                items.append(
                    .group(
                        id: seasonId,
                        name: seasonLabel,
                        items: seasonChannels.map { .channel($0) },
                        channelCount: seasonChannels.count
                    )
                )
            }
        }

        items.append(contentsOf: otherChannels.map { .channel($0) })
        return items
    }

    private static func commonPrefix(_ str1: String, _ str2: String) -> Substring? {
        var idx1 = str1.startIndex
        var idx2 = str2.startIndex

        while idx1 < str1.endIndex && idx2 < str2.endIndex && str1[idx1] == str2[idx2] {
            str1.formIndex(after: &idx1)
            str2.formIndex(after: &idx2)
        }

        var prefix = str1[..<idx1]
        while let last = prefix.last, last.isNumber {
            prefix = prefix.dropLast()
        }

        return prefix.count > 5 ? prefix : nil
    }
}
