import KodaCore
import SwiftUI
import UniformTypeIdentifiers

/// The watch history imported from Google Takeout: months of videos, searchable by title and
/// channel, each opening its watch page.
struct HistoryArchiveView: View {
    @Environment(Library.self) private var library
    @State private var archive: HistoryArchive?
    @State private var query = ""
    @State private var confirmsRemoval = false

    private struct Month: Identifiable {
        let id: Int
        let title: String
        var entries: [HistoryArchive.Entry]
    }

    /// The entries under their month, in the order they come (newest first).
    private func months(of entries: [HistoryArchive.Entry]) -> [Month] {
        let calendar = Calendar.current
        var result: [Month] = []
        for entry in entries {
            let parts = calendar.dateComponents([.year, .month], from: entry.date)
            let key = (parts.year ?? 0) * 100 + (parts.month ?? 0)
            if result.last?.id == key {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append(Month(id: key, title: entry.date.formatted(.dateTime.month(.wide).year()), entries: [entry]))
            }
        }
        return result
    }

    private func matches(_ entries: [HistoryArchive.Entry]) -> [HistoryArchive.Entry] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedStandardContains(text) || ($0.channel?.localizedStandardContains(text) ?? false)
        }
    }

    var body: some View {
        Group {
            if let archive {
                if archive.entries.isEmpty {
                    ContentUnavailableView("Nothing Imported", systemImage: "clock.arrow.circlepath",
                                           description: Text("Import your YouTube watch history from Google Takeout in Settings, Back Up and Restore."))
                } else {
                    let shown = matches(archive.entries)
                    List {
                        if shown.isEmpty {
                            ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                        }
                        ForEach(months(of: shown)) { month in
                            Section(month.title) {
                                ForEach(month.entries) { entry in
                                    NavigationLink(value: Route.video(entry.video)) { VideoRow(video: entry.video, thumbnailWidth: 120) }
                                        .videoMenu(entry.video)
                                        .listRowBackground(Color.clear)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .searchable(text: $query, prompt: "Titles and channels")
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Earlier on YouTube")
        .toolbar {
            if let archive, !archive.entries.isEmpty {
                ToolbarItem {
                    Menu {
                        Button("Remove Imported History…", systemImage: "trash", role: .destructive) { confirmsRemoval = true }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .confirmationDialog("Remove the imported history?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let directory = library.directory { HistoryArchive.remove(from: directory) }
                archive = HistoryArchive()
            }
        } message: {
            Text("This list goes. Your watched videos, summaries and moments stay. You can import the file again.")
        }
        .task(id: library.directory) {
            guard let directory = library.directory else { return archive = HistoryArchive() }
            archive = await Task.detached(priority: .userInitiated) { HistoryArchive.load(from: directory) }.value
        }
    }
}

/// A way into the imported history; `count` is how many videos it holds (the page that shows
/// this reads it, because a view with nothing to show has nowhere to load it).
struct HistoryArchiveLink: View {
    let count: Int

    var body: some View {
        if count > 0 {
            NavigationLink(value: Route.historyArchive) {
                Label("Earlier on YouTube", systemImage: "clock.arrow.circlepath").badge(count)
            }
        }
    }

    /// How many videos a profile's imported history holds.
    static func count(in directory: URL?) async -> Int {
        guard let directory else { return 0 }
        return await Task.detached(priority: .utility) { HistoryArchive.load(from: directory).entries.count }.value
    }
}

extension View {
    /// Picks a Takeout `watch-history.json` and adds its videos to the profile's earlier history.
    func takeoutHistoryImporter(isPresented: Binding<Bool>, outcome: Binding<String?>) -> some View {
        modifier(TakeoutHistoryImporter(isPresented: isPresented, outcome: outcome))
    }
}

private struct TakeoutHistoryImporter: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var outcome: String?
    @Environment(Library.self) private var library
    @State private var reading = false

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result, let directory = library.directory else { return }
                reading = true
                Task {
                    // The read, the parse and the write are heavy for years of history.
                    let done = await Task.detached(priority: .userInitiated) { () -> Result<HistoryArchive.ImportSummary, Error> in
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return Result { try HistoryArchive.importTakeout(Data(contentsOf: url, options: .mappedIfSafe), into: directory) }
                    }.value
                    reading = false
                    switch done {
                    case .success(let summary): outcome = summary.sentence
                    case .failure(let error): outcome = (error as? TakeoutHistory.ReadError)?.localizedDescription ?? "Koda couldn't read that file."
                    }
                }
            }
            .overlay {
                if reading {
                    ProgressView("Reading your history…")
                        .padding(24)
                        .background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
    }
}

enum TakeoutImportText {
    static let explanation = "Brings in the videos you watched on YouTube before Koda. In Google Takeout choose only YouTube, then History, pick the JSON format, and choose the watch-history.json file from the download (unzip it in Files first). It is read on this device and not sent anywhere; the videos are listed under Earlier on YouTube, and Search Inside Saved Videos reads their captions, slowly, when it is on. They stay on this device."
}
