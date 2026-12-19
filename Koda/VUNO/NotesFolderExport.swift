import KodaCore
import SwiftUI
import UniformTypeIdentifiers

/// The library's notes written to a folder the listener chose, as plain Markdown files: one per
/// video, in a folder for its topic, for Obsidian or Notes. Chosen once; Update writes it again.
@MainActor
@Observable
final class NotesFolderExport {
    private static let bookmarkKey = "koda.notesFolder.bookmark"
    private static let nameKey = "koda.notesFolder.name"

    private(set) var isWriting = false
    /// "Wrote 42 notes" or what went wrong, until the next run.
    private(set) var result: String?
    /// The chosen folder's name; nil before one is chosen.
    private(set) var folderName: String? = UserDefaults.standard.string(forKey: nameKey)

    func choose(_ url: URL, app: AppModel) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = .withSecurityScope
        #else
        let options: URL.BookmarkCreationOptions = []
        #endif
        guard let data = try? url.bookmarkData(options: options) else { return result = "Couldn't keep that folder." }
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.nameKey)
        folderName = url.lastPathComponent
        await write(to: url, app: app)
    }

    func update(app: AppModel) async {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return result = "Choose a folder first." }
        var stale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = .withSecurityScope
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        guard let url = try? URL(resolvingBookmarkData: data, options: options, bookmarkDataIsStale: &stale) else {
            return result = "Koda can no longer reach that folder. Choose it again."
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        await write(to: url, app: app)
    }

    private func write(to folder: URL, app: AppModel) async {
        guard !isWriting else { return }
        isWriting = true
        defer { isWriting = false }
        await app.readVideos.reload(library: app.library)
        var videos = app.readVideos.videos
        let known = Set(videos.map(\.id))
        videos += app.library.savedMoments.map(\.video).filter { !known.contains($0.id) }
        var seen = Set<String>()
        let entries = videos.filter { seen.insert($0.id).inserted }.compactMap { video -> NotesFolder.Entry? in
            app.notes(for: video).map { NotesFolder.Entry(video: video, topic: app.digests.digests[video.id]?.topic, markdown: $0) }
        }
        guard !entries.isEmpty else { return result = "There are no notes yet: summarize or save a moment from a video first." }
        let files = NotesFolder.files(for: entries)
        let root = folder.appending(path: "Koda Notes", directoryHint: .isDirectory)
        let written = await Task.detached(priority: .utility) { () -> Int? in
            let manager = FileManager.default
            var count = 0
            for file in files {
                let url = root.appending(path: file.path)
                do {
                    try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(file.text.utf8).write(to: url, options: .atomic)
                    count += 1
                } catch { return nil }
            }
            return count
        }.value
        result = written.map { "Wrote \($0) \($0 == 1 ? "note" : "notes") to “Koda Notes” in \(folder.lastPathComponent)." }
            ?? "Couldn't write to that folder."
    }
}

/// Insights' menu for the notes folder.
struct NotesFolderMenu: View {
    @Environment(AppModel.self) private var app
    @State private var choosing = false

    var body: some View {
        let export = app.notesFolder
        Menu {
            if let name = export.folderName {
                Button("Update Notes in “\(name)”", systemImage: "arrow.triangle.2.circlepath") { Task { await export.update(app: app) } }
            }
            Button(export.folderName == nil ? "Export Notes to a Folder…" : "Choose Another Folder…", systemImage: "folder") { choosing = true }
        } label: {
            Label("Notes Folder", systemImage: "folder")
        }
        .disabled(export.isWriting)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { picked in
            if case .success(let url) = picked { Task { await export.choose(url, app: app) } }
        }
    }
}
