import SwiftUI

nonisolated private struct DisplayedCategory: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let items: [ChannelItem]
}

nonisolated private struct SidebarFilterInputs: Equatable, Sendable {
    let categories: [Category]
    let visibleCategories: Set<String>
    let searchText: String
    let sortAscending: Bool
    let enableChannelGrouping: Bool
}

struct SidebarView: View {
    let playlistManager: PlaylistManager
    @Binding var selectedChannel: Channel?
    @Binding var expandedCategories: Set<UUID>
    @State private var searchText = ""
    @State private var previousSearchText = ""
    @State private var showingFilterSheet = false
    @State private var sortAscending = true
    @State private var displayedCategories: [DisplayedCategory] = []
    @AppStorage("showChannelIcons") private var showChannelIcons = true
    @AppStorage("enableChannelGrouping") private var enableChannelGrouping = true

    @State private var expandedGroups: Set<String> = []

    private var filterInputs: SidebarFilterInputs {
        SidebarFilterInputs(
            categories: playlistManager.categories,
            visibleCategories: playlistManager.visibleCategories,
            searchText: searchText,
            sortAscending: sortAscending,
            enableChannelGrouping: enableChannelGrouping
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Custom Header
            HStack {
                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search", text: $searchText)
                        .textFieldStyle(.plain)
                }
                .padding(6)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(.rect(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                )

                Button {
                    withAnimation {
                        sortAscending.toggle()
                    }
                } label: {
                    Image(systemName: sortAscending ? "textformat.abc" : "textformat.abc.dottedunderline")
                        .help(sortAscending ? "Sort Z-A" : "Sort A-Z")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)

                Button {
                    showingFilterSheet = true
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .help("Filter Categories")
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            ZStack {
                List(selection: $selectedChannel) {
                    ForEach(displayedCategories) { category in
                        DisclosureGroup(
                            isExpanded: Binding(
                                get: { expandedCategories.contains(category.id) },
                                set: { isExpanded in
                                    if isExpanded {
                                        expandedCategories.insert(category.id)
                                    } else {
                                        expandedCategories.remove(category.id)
                                    }
                                }
                            )
                        ) {
                            ChannelListView(
                                items: category.items,
                                selectedChannel: $selectedChannel,
                                expandedGroups: $expandedGroups,
                                playlistManager: playlistManager,
                                showChannelIcons: showChannelIcons
                            )
                        } label: {
                            Text(category.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                        }
                    }
                }
                .listStyle(.sidebar)

                if playlistManager.isLoading {
                    Color(nsColor: .windowBackgroundColor)
                        .opacity(0.8)
                        .ignoresSafeArea()

                    VStack {
                        ProgressView()
                            .scaleEffect(1.5)
                        Text("Loading Channels...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                }
            }
        }
        .sheet(isPresented: $showingFilterSheet) {
            CategoryFilterView(playlistManager: playlistManager)
        }
        .task(id: filterInputs) {
            let inputs = filterInputs
            let searchChanged = inputs.searchText != previousSearchText
            previousSearchText = inputs.searchText

            if searchChanged && !inputs.searchText.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }

            let computed = await Self.computeDisplayedCategories(from: inputs)
            guard !Task.isCancelled else { return }
            displayedCategories = computed
        }
        .onChange(of: selectedChannel) { _, newChannel in
            if let channel = newChannel,
               let category = playlistManager.categories.first(where: { cat in
                   cat.channels.contains(where: { $0.id == channel.id })
               }) {
                expandedCategories.insert(category.id)
            }
        }
    }

    private static func computeDisplayedCategories(
        from inputs: SidebarFilterInputs
    ) async -> [DisplayedCategory] {
        let visibleCats = inputs.categories.filter {
            inputs.visibleCategories.contains($0.name)
        }

        let trimmedQuery = inputs.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSearching = trimmedQuery.count >= 2

        // Fast path: default A–Z sort with no active search uses pre-cached groups directly
        if !isSearching && inputs.sortAscending {
            return visibleCats.map { category in
                let items: [ChannelItem]
                if inputs.enableChannelGrouping {
                    items = category.groupedChannels ?? ChannelGrouper.groupChannels(category.channels)
                } else {
                    items = category.channels.map(ChannelItem.channel)
                }
                return DisplayedCategory(id: category.id, name: category.name, items: items)
            }
        }

        // Background path: filter, sort, and regroup off the main actor
        let sortAsc = inputs.sortAscending
        let groupEnabled = inputs.enableChannelGrouping

        return await Task.detached(priority: .userInitiated) {
            var results: [DisplayedCategory] = []
            results.reserveCapacity(visibleCats.count)

            for category in visibleCats {
                if Task.isCancelled { return [] }

                let matchingChannels: [Channel]
                if isSearching {
                    matchingChannels = category.channels.filter {
                        $0.name.localizedCaseInsensitiveContains(trimmedQuery)
                    }
                    if matchingChannels.isEmpty { continue }
                } else {
                    matchingChannels = category.channels
                }

                let items: [ChannelItem]
                if groupEnabled {
                    items = ChannelGrouper.groupChannels(matchingChannels, sortAscending: sortAsc)
                } else {
                    let sorted = matchingChannels.sorted {
                        sortAsc ? ($0.name < $1.name) : ($0.name > $1.name)
                    }
                    items = sorted.map(ChannelItem.channel)
                }

                results.append(
                    DisplayedCategory(id: category.id, name: category.name, items: items)
                )
            }

            return results
        }.value
    }
}

struct ChannelListView: View {
    let items: [ChannelItem]
    @Binding var selectedChannel: Channel?
    @Binding var expandedGroups: Set<String>
    let playlistManager: PlaylistManager
    let showChannelIcons: Bool

    var body: some View {
        ForEach(items) { item in
            switch item {
            case .channel(let channel):
                ChannelRow(channel: channel, showIcon: showChannelIcons)
                    .tag(channel)
                    .contextMenu {
                        Button {
                            selectedChannel = channel
                        } label: {
                            Label("Play", systemImage: "play.fill")
                        }

                        Divider()

                        Button(role: .destructive) {
                            playlistManager.blockChannel(channel)
                        } label: {
                            Label("Remove Channel", systemImage: "trash")
                        }
                    }

            case .group(let id, let name, let subItems, let channelCount):
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { expandedGroups.contains(id) },
                        set: { isExpanded in
                            if isExpanded {
                                expandedGroups.insert(id)
                            } else {
                                expandedGroups.remove(id)
                            }
                        }
                    )
                ) {
                    ChannelListView(
                        items: subItems,
                        selectedChannel: $selectedChannel,
                        expandedGroups: $expandedGroups,
                        playlistManager: playlistManager,
                        showChannelIcons: showChannelIcons
                    )
                } label: {
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(name)
                            .font(.subheadline)
                        Spacer()
                        Text("\(channelCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .background(Color.secondary.opacity(0.2))
                            .clipShape(.rect(cornerRadius: 4))
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

struct ChannelRow: View {
    let channel: Channel
    let showIcon: Bool

    var body: some View {
        HStack {
            if showIcon {
                if let logo = channel.logoURL {
                    AsyncImageView(url: logo)
                        .frame(width: 30, height: 30)
                        .clipShape(.rect(cornerRadius: 4))
                } else {
                    Image(systemName: "tv")
                        .frame(width: 30, height: 30)
                }
            }

            Text(channel.name)
                .lineLimit(1)
            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct CategoryFilterView: View {
    let playlistManager: PlaylistManager
    @Environment(\.dismiss) private var dismiss
    @State private var isEditMode = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(playlistManager.categories) { category in
                    HStack {
                        if isEditMode {
                            Image(systemName: "line.3.horizontal")
                                .foregroundStyle(.secondary)
                        }
                        Toggle(
                            category.name,
                            isOn: Binding(
                                get: { playlistManager.visibleCategories.contains(category.name) },
                                set: { _ in playlistManager.toggleCategoryVisibility(category.name) }
                            )
                        )
                    }
                }
                .onMove { source, destination in
                    playlistManager.moveCategory(from: source, to: destination)
                }
            }
            .navigationTitle("Manage Categories")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button(isEditMode ? "Done Editing" : "Reorder") {
                        isEditMode.toggle()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 350, minHeight: 450)
    }
}
