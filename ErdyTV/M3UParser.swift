import Foundation

nonisolated struct Channel: Identifiable, Hashable, Sendable {
    private static let vodExtensions: Set<String> = [
        "mp4", "mkv", "avi", "mov", "flv", "wmv"
    ]
    nonisolated(unsafe) private static let episodePattern = /(?:S\d+E\d+|\sE\d+|Season\s*\d+)/.ignoresCase()

    let id: UUID
    let name: String
    let logoURL: URL?
    let streamURL: URL
    let group: String
    let isLive: Bool

    init(
        id: UUID = UUID(),
        name: String,
        logoURL: URL?,
        streamURL: URL,
        group: String
    ) {
        self.id = id
        self.name = name
        self.logoURL = logoURL
        self.streamURL = streamURL
        self.group = group
        self.isLive = Self.computeIsLive(name: name, streamURL: streamURL)
    }

    private static func computeIsLive(name: String, streamURL: URL) -> Bool {
        let ext = streamURL.pathExtension.lowercased()
        if vodExtensions.contains(ext) {
            return false
        }
        return name.firstMatch(of: episodePattern) == nil
    }
}

nonisolated struct Category: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    var channels: [Channel]
    var groupedChannels: [ChannelItem]?

    init(
        id: UUID = UUID(),
        name: String,
        channels: [Channel],
        groupedChannels: [ChannelItem]? = nil
    ) {
        self.id = id
        self.name = name
        self.channels = channels
        self.groupedChannels = groupedChannels
    }
}

nonisolated enum M3UParser {
    static func parse(content: String) -> [Category] {
        var categories: [String: [Channel]] = [:]
        var currentGroup = "Uncategorized"
        var currentLogo: URL?
        var currentName: String?

        var lineStart = content.startIndex
        let endIndex = content.endIndex

        while lineStart < endIndex {
            var lineEnd = lineStart
            while lineEnd < endIndex && !content[lineEnd].isNewline {
                content.formIndex(after: &lineEnd)
            }

            let trimmed = trimWhitespace(content[lineStart..<lineEnd])

            // Advance past all consecutive newline characters
            lineStart = lineEnd
            while lineStart < endIndex && content[lineStart].isNewline {
                content.formIndex(after: &lineStart)
            }

            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("#EXTINF") {
                currentGroup = extractAttribute("group-title", from: trimmed) ?? "Uncategorized"
                if currentGroup.isEmpty {
                    currentGroup = "Uncategorized"
                }

                if let logoString = extractAttribute("tvg-logo", from: trimmed), !logoString.isEmpty {
                    currentLogo = URL(string: logoString)
                } else {
                    currentLogo = nil
                }

                if let commaIndex = trimmed.lastIndex(of: ",") {
                    let afterComma = trimmed[trimmed.index(after: commaIndex)...]
                    let nameSlice = trimWhitespace(afterComma)
                    currentName = nameSlice.isEmpty ? "Unknown Channel" : String(nameSlice)
                } else {
                    currentName = "Unknown Channel"
                }
            } else if !trimmed.hasPrefix("#") {
                if let name = currentName, let url = URL(string: String(trimmed)) {
                    let channel = Channel(
                        name: name,
                        logoURL: currentLogo,
                        streamURL: url,
                        group: currentGroup
                    )
                    categories[currentGroup, default: []].append(channel)
                }

                currentName = nil
                currentLogo = nil
                currentGroup = "Uncategorized"
            }
        }

        return categories
            .map { Category(name: $0.key, channels: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func trimWhitespace(_ slice: Substring) -> Substring {
        var start = slice.startIndex
        var end = slice.endIndex

        while start < end && slice[start].isWhitespace {
            slice.formIndex(after: &start)
        }
        while end > start {
            let prev = slice.index(before: end)
            if slice[prev].isWhitespace {
                end = prev
            } else {
                break
            }
        }
        return slice[start..<end]
    }

    private static func extractAttribute(_ attribute: String, from line: Substring) -> String? {
        let key = "\(attribute)="
        guard let keyRange = line.range(of: key, options: .caseInsensitive) else {
            return nil
        }

        let remainder = line[keyRange.upperBound...]
        guard let firstChar = remainder.first else {
            return nil
        }

        if firstChar == "\"" || firstChar == "'" {
            let afterQuote = remainder.dropFirst()
            guard let closingQuote = afterQuote.firstIndex(of: firstChar) else {
                return nil
            }
            return String(afterQuote[..<closingQuote])
        } else {
            // Unquoted value terminated by space or comma
            let end = remainder.firstIndex(where: { $0.isWhitespace || $0 == "," }) ?? remainder.endIndex
            return String(remainder[..<end])
        }
    }
}
