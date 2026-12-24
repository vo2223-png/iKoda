import KodaCore
import SwiftUI

/// The smart lists as rows of Library, with a way to make one.
struct SmartListsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    /// The list being made or changed; the page that holds this section presents its editor.
    @Binding var editing: SmartList?

    var body: some View {
        Section("Smart Lists") {
            ForEach(library.smartLists) { list in
                NavigationLink(value: Route.smartList(list.id)) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(list.name)
                            Text(list.criteria).font(.scaled(.caption)).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "sparkle.magnifyingglass")
                    }
                    .badge(app.readVideos.matches(list, library: library, digests: app.digests.digests).count)
                }
                .contextMenu {
                    Button("Edit…", systemImage: "pencil") { editing = list }
                    Button("Delete", systemImage: "trash", role: .destructive) { library.deleteSmartList(list.id) }
                }
            }
            .onDelete { offsets in
                for index in offsets { library.deleteSmartList(library.smartLists[index].id) }
            }
            Button("New Smart List", systemImage: "plus") { editing = SmartList(name: "") }
        }
        .listRowBackground(Color.clear)
        .task { await app.readVideos.reload(library: library) }
    }
}

/// The videos a smart list asks for, as they are now.
struct SmartListView: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var editing: SmartList?
    @State private var confirming: [Video]?

    var body: some View {
        Group {
            if let list = library.smartLists.first(where: { $0.id == id }) {
                let videos = app.readVideos.matches(list, library: library, digests: app.digests.digests)
                if Platform.isMac {
                    MacPage {
                        MacPageTitle(title: list.name, subtitle: list.criteria) {
                            Button("Edit", systemImage: "pencil") { editing = list }.labelStyle(.iconOnly)
                        }
                        if videos.isEmpty { empty } else { VideoCardGrid(videos: videos, summarize: { confirming = [$0] }, showsMarks: true) }
                    }
                } else {
                    List {
                        Section {
                            if videos.isEmpty { empty.listRowBackground(Color.clear) }
                            ForEach(videos) { video in
                                NavigationLink(value: Route.video(video)) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        VideoRow(video: video, showsMark: true).fixedSize(horizontal: false, vertical: true)
                                        DigestText(video: video)
                                    }
                                }
                                .videoMenu(video)
                                .listRowBackground(Color.clear)
                            }
                        } header: {
                            Text(list.criteria)
                        }
                    }
                    .listStyle(.plain)
                    .toolbar { ToolbarItem { Button("Edit", systemImage: "pencil") { editing = list } } }
                }
            } else {
                ContentUnavailableView("Smart List Not Found", systemImage: "sparkle.magnifyingglass")
            }
        }
        .navigationTitle(library.smartLists.first { $0.id == id }?.name ?? "Smart List")
        .summarizeConfirmation($confirming)
        .sheet(item: $editing) { SmartListEditor(list: $0).appEnvironment(app) }
        .task { await app.readVideos.reload(library: library) }
        .digestsLoaded()
    }

    private var empty: some View {
        ContentUnavailableView("Nothing Matches", systemImage: "sparkle.magnifyingglass",
                               description: Text("Videos appear here as Koda reads them and they fit the list."))
            .frame(maxWidth: .infinity, minHeight: 280)
    }
}

/// Makes or changes a smart list.
struct SmartListEditor: View {
    @State var list: SmartList
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    private var length: Binding<SmartList.Length> {
        Binding { list.length } set: { list.length = $0 }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Name", text: $list.name) }
                let topics = VideoDigester.topicCounts(in: app.readVideos.videos, digests: app.digests.digests)
                if !topics.isEmpty {
                    Section("Topics") {
                        ForEach(topics, id: \.topic) { item in
                            Toggle("\(item.topic) · \(item.count)", isOn: Binding(
                                get: { list.topics.contains(item.topic) },
                                set: { on in
                                    if on { list.topics.append(item.topic) } else { list.topics.removeAll { $0 == item.topic } }
                                }))
                        }
                    }
                }
                Section {
                    Picker("Length", selection: length) {
                        ForEach(SmartList.Length.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Only videos not watched", isOn: $list.unwatchedOnly)
                    Toggle("Only videos with no summary yet", isOn: $list.withoutSummary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(list.name.isEmpty ? "New Smart List" : list.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var saved = list
                        if saved.name.trimmingCharacters(in: .whitespaces).isEmpty { saved.name = saved.criteria }
                        library.save(smartList: saved)
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 440)
        #endif
        .presentationDetents([.medium, .large])
    }
}
