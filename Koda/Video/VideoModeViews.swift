import KodaCore
import SwiftUI

/// Music or Video: the whole app follows it, as Koda for Android's toggle does.
///
/// iPhone: one glass button at the top of each Home naming the mode, which opens the system menu
/// with both, the way Mail and Photos switch what a screen shows; a segmented control squeezed
/// into the bar beside the profile button read as two cramped buttons. Mac: a segmented control
/// heading the sidebar, as Mac apps head their sidebars.
struct ModeToggle: View {
    @Environment(AppModel.self) private var app

    private var mode: Binding<AppSettings.Mode> {
        Binding(get: { app.settings.mode }, set: { mode in
            withAnimation(.smooth) { app.settings.mode = mode }
        })
    }

    var body: some View {
        Group {
            if Platform.isMac {
                Picker("Mode", selection: mode) {
                    ForEach(AppSettings.Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            } else {
                Menu {
                    Picker("Mode", selection: mode) {
                        ForEach(AppSettings.Mode.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: app.settings.mode.systemImage)
                            .contentTransition(.symbolEffect(.replace))
                        Text(app.settings.mode.title)
                        Image(systemName: "chevron.down")
                            .font(.scaled(.caption2).weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .font(.scaled(.subheadline).weight(.semibold))
                    .padding(.horizontal, 4)
                }
                .accessibilityLabel("Mode")
                .accessibilityValue(app.settings.mode.title)
                .accessibilityHint("Switches between music and videos")
            }
        }
        .sensoryFeedback(.selection, trigger: app.settings.mode)
    }
}

/// Video mode's Search tab: YouTube's results, channels first.
struct VideoSearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var search = VideoSearchModel()

    var body: some View {
        @Bindable var search = search
        ScrollView {
            if search.submitted != nil {
                VideoSearchResultsView(model: search)
            } else {
                VStack(alignment: .leading, spacing: 26) {
                    ExploreGrid()
                    if !library.watched.isEmpty {
                        RecentlyWatchedShelf(videos: Array(library.watched.prefix(12)))
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("Search")
        .searchable(text: $search.query, prompt: "Videos, channels and playlists")
        .onSubmit(of: .search) { Task { await search.search(search.query, music: app.music) } }
        .onChange(of: search.query) { _, text in if text.isEmpty { search.clear() } }
    }
}

/// Video mode's Library: Watch Later, Liked Videos and the channels followed (signed in), then
/// what was watched, most recent first, to go back to or remove.
struct VideoLibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var confirmsClear = false
    @State private var options = DigestListOptions()
    /// The videos to summarize once the listener has confirmed who reads them.
    @State private var confirming: [Video]?
    @State private var query = ""
    @State private var editingSmartList: SmartList?
    /// Videos imported from Takeout, for the row that opens them.
    @State private var archivedCount = 0

    private var signedIn: Bool { !Platform.isMac && app.roster.active.isSignedIn && !app.roster.active.isExpired }
    /// Downloads get a row once there is one; the Mac lists them in the sidebar.
    private var hasDownloads: Bool { !Platform.isMac && !app.videoDownloads.videos.isEmpty }

    var body: some View {
        Group {
            if Platform.isMac {
                MacPage {
                    MacPageTitle(title: "Watched") {
                        HistoryArchiveLink(count: archivedCount).labelStyle(.iconOnly)
                        if !library.watched.isEmpty {
                            digestMenu.labelStyle(.iconOnly)
                            Button("Clear…") { confirmsClear = true }
                        }
                    }
                    if library.watched.isEmpty {
                        empty.frame(maxWidth: .infinity, minHeight: 320)
                    } else {
                        DigestFilterBar(options: $options, videos: library.watched)
                        let sections = options.sections(library.watched, digests: app.digests.digests)
                        if sections.allSatisfy({ $0.videos.isEmpty }) {
                            DigestNoMatches(options: $options)
                        }
                        ForEach(sections) { section in
                            if !section.title.isEmpty {
                                Text(section.title)
                                    .font(.scaled(.subheadline).weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, VideoMetrics.side)
                            }
                            VideoCardGrid(videos: section.videos, remove: { library.removeWatched($0.id) },
                                          summarize: { confirming = [$0] }, showsMarks: true)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) { DigestProgressBar() }
            } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                LibraryVideoSearchResults(query: query)
            } else {
                List {
                    Section {
                        if hasDownloads {
                            NavigationLink(value: Route.videoDownloads) {
                                Label("Downloads", systemImage: "arrow.down.circle")
                            }
                        }
                        if signedIn {
                            NavigationLink(value: Route.videoPlaylist(id: "WL", title: "Watch Later")) {
                                Label("Watch Later", systemImage: "clock")
                            }
                            NavigationLink(value: Route.videoPlaylist(id: "LL", title: "Liked Videos")) {
                                Label("Liked Videos", systemImage: "hand.thumbsup")
                            }
                        }
                        NavigationLink(value: Route.savedVideoPlaylists) {
                            Label("Playlists", systemImage: "list.bullet.rectangle")
                                .badge(library.videoPlaylists.count)
                        }
                        if signedIn {
                            NavigationLink(value: Route.subscribedChannels) {
                                Label("Channels", systemImage: "person.2")
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .font(.scaled(.body).weight(.medium))
                    if !library.watched.isEmpty {
                        Section {
                            NavigationLink(value: Route.videoInsights) {
                                Label("Insights", systemImage: "chart.bar")
                            }
                        }
                        .listRowBackground(Color.clear)
                        .font(.scaled(.body).weight(.medium))
                    }
                    SmartListsSection(editing: $editingSmartList)
                    if archivedCount > 0 {
                        Section { HistoryArchiveLink(count: archivedCount) }
                            .listRowBackground(Color.clear)
                            .font(.scaled(.body).weight(.medium))
                    }
                    if !library.savedMoments.isEmpty {
                        Section {
                            NavigationLink(value: Route.savedMoments) {
                                Label("Saved Moments", systemImage: "bookmark")
                                    .badge(library.savedMoments.count)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .font(.scaled(.body).weight(.medium))
                    }
                    let sections = options.sections(library.watched, digests: app.digests.digests)
                    ForEach(sections) { section in
                        Section {
                            if section.id == sections.first?.id, !library.watched.isEmpty {
                                DigestFilterBar(options: $options, videos: library.watched)
                                    .listRowInsets(EdgeInsets())
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(Color.clear)
                                if section.videos.isEmpty {
                                    DigestNoMatches(options: $options).listRowSeparator(.hidden).listRowBackground(Color.clear)
                                }
                            }
                            ForEach(section.videos) { video in
                                NavigationLink(value: Route.video(video)) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        // Its own height, or the list squeezes the picture beside a summary.
                                        VideoRow(video: video, showsMark: true).fixedSize(horizontal: false, vertical: true)
                                        DigestText(video: video)
                                    }
                                }
                                .swipeActions {
                                    Button("Remove", systemImage: "trash", role: .destructive) {
                                        withAnimation { library.removeWatched(video.id) }
                                    }
                                }
                                .videoMenu(video) {
                                    if case .available = app.digests.status(video) {
                                        Button("Summarize", systemImage: "sparkles") { confirming = [video] }
                                    }
                                    if !app.digests.rewritable(in: [video]).isEmpty {
                                        Button("Rewrite Summary", systemImage: "arrow.triangle.2.circlepath") { confirming = [video] }
                                    }
                                    Button("Remove from Watched", systemImage: "trash", role: .destructive) {
                                        withAnimation { library.removeWatched(video.id) }
                                    }
                                }
                                .listRowBackground(Color.clear)
                            }
                        } header: {
                            if !section.title.isEmpty {
                                sectionTitle(section.title)
                            } else if (signedIn || hasDownloads || !library.savedMoments.isEmpty), !library.watched.isEmpty {
                                sectionTitle("History")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .overlay { if library.watched.isEmpty, !signedIn, !hasDownloads { empty } }
                .safeAreaInset(edge: .bottom) { DigestProgressBar() }
                .toolbar {
                    if !library.watched.isEmpty {
                        ToolbarItem { digestMenu }
                        ToolbarItem { Button("Clear", role: .destructive) { confirmsClear = true } }
                    }
                }
            }
        }
        .animation(.smooth, value: app.digests.isRunning)
        .summarizeConfirmation($confirming)
        .digestsLoaded()
        .task(id: library.directory) { archivedCount = await HistoryArchiveLink.count(in: library.directory) }
        .navigationTitle(Platform.isMac ? "Watched" : "Library")
        .sheet(item: $editingSmartList) { SmartListEditor(list: $0).appEnvironment(app) }
        #if os(iOS)
        .searchable(text: $query, prompt: "Search your videos")
        #endif
        .confirmationDialog("Clear what you've watched?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Watched", role: .destructive) {
                for video in library.watched { library.removeWatched(video.id) }
            }
        } message: {
            Text("Videos you've watched are removed from this list and no longer shape the Home feed.")
        }
    }

    /// A list's heading, as the shelves on Home have theirs: bold and in the text colour, on the
    /// page itself and not in a band of its own.
    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.scaled(.title3).bold())
            .foregroundStyle(Color.primary)
            .textCase(nil)
    }

    private var digestMenu: some View {
        DigestMenu(options: $options, originalTitle: "Recently Watched", scope: "Your History", videos: library.watched, confirming: $confirming)
    }

    private var empty: some View {
        ContentUnavailableView("Nothing Watched Yet", systemImage: "play.rectangle",
                               description: Text("Videos you watch appear here."))
    }
}

/// The topics to browse before searching: a grid of glass tiles.
private struct ExploreGrid: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Explore").font(.scaled(.title3).bold())
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(ExploreTopic.allCases) { topic in
                    NavigationLink(value: Route.explore(topic)) {
                        Label(topic.title, systemImage: topic.systemImage)
                            .font(.scaled(.subheadline).weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, 14)
                            .background(.fill.quinary, in: .rect(cornerRadius: 14, style: .continuous))
                            .contentShape(.rect(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, VideoMetrics.side)
    }
}
