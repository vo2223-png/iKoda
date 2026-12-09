import KodaCore
import SwiftUI
import UniformTypeIdentifiers

/// Finds each track of an exported playlist on YouTube Music, one search at a time (a
/// hundred at once would only earn a rate limit), and keeps what it found and what it didn't.
@MainActor
@Observable
final class PlaylistImportModel {
    /// The most tracks one import reads; a longer file is cut here and the sheet says so.
    nonisolated static let limit = 500

    let tracks: [ImportedTrack]
    let wasCut: Bool
    private(set) var checked = 0
    private(set) var found: [Song] = []
    private(set) var missing: [ImportedTrack] = []
    private(set) var isRunning = false
    private(set) var stoppedEarly = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(tracks: [ImportedTrack]) {
        self.tracks = Array(tracks.prefix(Self.limit))
        wasCut = tracks.count > Self.limit
    }

    var isDone: Bool { !isRunning && checked > 0 }

    func start(using music: YouTubeMusic) {
        guard task == nil else { return }
        isRunning = true
        task = Task { [tracks] in
            for track in tracks {
                if Task.isCancelled { break }
                do {
                    let results = try await music.search(track.query, filter: .songs)
                    if let song = PlaylistImport.match(track, in: results.songs + results.topSongs) {
                        // A playlist never holds a song twice.
                        if !found.contains(where: { $0.id == song.id }) { found.append(song) }
                    } else {
                        missing.append(track)
                    }
                } catch is CancellationError {
                    break
                } catch {
                    // No connection or a rate limit: what's left would fail the same way.
                    stoppedEarly = true
                    break
                }
                checked += 1
            }
            isRunning = false
            task = nil
        }
    }

    func stop() {
        task?.cancel()
    }
}

/// Choose a playlist file, see what Koda found for it, and make the playlist.
struct PlaylistImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var model: PlaylistImportModel
    @State private var name: String

    init(name: String, tracks: [ImportedTrack]) {
        _model = State(initialValue: PlaylistImportModel(tracks: tracks))
        _name = State(initialValue: name)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Playlist name", text: $name)
                }
                Section {
                    if model.isRunning {
                        ProgressView(value: Double(model.checked), total: Double(max(model.tracks.count, 1))) {
                            Text("Finding songs…")
                        } currentValueLabel: {
                            Text("\(model.checked) of \(model.tracks.count)")
                        }
                    } else {
                        Label("\(model.found.count) of \(model.tracks.count) songs found", systemImage: "checkmark.circle")
                    }
                } footer: {
                    if model.wasCut {
                        Text("Only the first \(PlaylistImportModel.limit) songs are read.")
                    } else if model.stoppedEarly {
                        Text("Koda lost its connection before the end, so the rest weren't looked up.")
                    }
                }
                if !model.missing.isEmpty {
                    Section {
                        ForEach(model.missing, id: \.self) { track in
                            VStack(alignment: .leading) {
                                Text(track.title)
                                if !track.artist.isEmpty {
                                    Text(track.artist).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("Not Found")
                    } footer: {
                        Text("Koda adds a song only when its title and artist both match, so these were left out rather than guessed.")
                    }
                }
            }
            .navigationTitle("Import Playlist")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.stop(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let title = name.trimmingCharacters(in: .whitespaces)
                        _ = library.createPlaylist(named: title.isEmpty ? "Imported Playlist" : title, songs: model.found)
                        dismiss()
                    }
                    .disabled(model.isRunning || model.found.isEmpty)
                }
            }
        }
        .onAppear { model.start(using: app.music) }
        .onDisappear { model.stop() }
        .interactiveDismissDisabled(model.isRunning)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}

extension View {
    /// Picks a CSV or text playlist export and opens the sheet that finds its songs.
    func playlistFileImporter(isPresented: Binding<Bool>, outcome: Binding<String?>) -> some View {
        modifier(PlaylistFileImporter(isPresented: isPresented, outcome: outcome))
    }
}

private struct PlaylistFileImporter: ViewModifier {
    private struct Pending: Identifiable {
        let id = UUID()
        let name: String
        let tracks: [ImportedTrack]
    }

    @Binding var isPresented: Bool
    @Binding var outcome: String?
    @Environment(AppModel.self) private var app
    @State private var pending: Pending?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
                    outcome = "Koda couldn't read that file."
                    return
                }
                let tracks = PlaylistImport.parse(text)
                if tracks.isEmpty {
                    outcome = "Koda found no songs in that file. It should be a CSV with Track Name and Artist columns, or one \"Artist - Title\" per line."
                } else {
                    pending = Pending(name: url.deletingPathExtension().lastPathComponent, tracks: tracks)
                }
            }
            .sheet(item: $pending) { pending in
                PlaylistImportSheet(name: pending.name, tracks: pending.tracks)
                    .appEnvironment(app)
            }
    }
}
