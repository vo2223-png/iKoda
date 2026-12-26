import KodaCore
import SwiftUI

/// The smart lists as cards, each with what it asks for and how many videos fit, and one to make another.
struct TVSmartListsRow: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Smart Lists").font(.tv(.title3)).fontWeight(.semibold).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(model.library.smartLists) { list in
                        let count = model.readVideos.matches(list, library: model.library, digests: model.digests).count
                        NavigationLink { TVSmartListPage(id: list.id) } label: {
                            card(list.name, list.criteria, count == 1 ? "1 video" : "\(count) videos", symbol: "sparkle.magnifyingglass")
                        }
                    }
                    NavigationLink { TVSmartListEditor(list: SmartList(name: "")) } label: {
                        card("New Smart List", "By topic, length and what you haven't watched", " ", symbol: "plus")
                    }
                }
                .buttonStyle(.card)
                .padding(.vertical, 30).padding(.horizontal, 8)
            }
            .scrollClipDisabled()
            .focusSection()
        }
    }

    private func card(_ title: String, _ detail: String, _ count: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.tv(.title2)).foregroundStyle(.secondary)
            Text(title).font(.tv(.callout)).fontWeight(.medium).lineLimit(1)
            Text(detail).font(.tv(.caption)).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            Text(count).font(.tv(.caption)).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: TVTheme.cardWidth, alignment: .leading)
    }
}

/// The videos a smart list asks for, as they are now.
struct TVSmartListPage: View {
    let id: UUID
    @Environment(TVModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var deletes = false

    var body: some View {
        let list = model.library.smartLists.first { $0.id == id }
        TVScrollPage(title: list?.name ?? "Smart List") {
            if let list {
                let videos = model.readVideos.matches(list, library: model.library, digests: model.digests)
                HStack(spacing: 24) {
                    NavigationLink { TVSmartListEditor(list: list) } label: { Label("Edit", systemImage: "pencil") }
                    Button(list.pinned == true ? "Unpin from Home" : "Pin to Home", systemImage: list.pinned == true ? "pin.slash" : "pin") {
                        var changed = list
                        changed.pinned = list.pinned != true
                        model.library.save(smartList: changed)
                    }
                    Button("Delete", systemImage: "trash") { deletes = true }
                    Text(list.criteria).font(.tv(.callout)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 60).padding(.top, 20)
                .focusSection()
                if videos.isEmpty {
                    TVStatus(message: "Nothing matches yet. Videos appear here as Koda reads their transcripts and they fit the list.")
                } else {
                    TVVideoGrid(videos: videos)
                }
            } else {
                TVEmptyPage(message: "This smart list was deleted.")
            }
        }
        .task { await model.reloadReadVideos() }
        .tvDialogs {
            $0.confirmationDialog("Delete this smart list?", isPresented: $deletes, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    model.library.deleteSmartList(id)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The videos in it stay.")
            }
        }
    }
}

/// Makes or changes a smart list.
struct TVSmartListEditor: View {
    @State var list: SmartList
    @Environment(TVModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                TextField("Name", text: $list.name)
                Picker("Length", selection: $list.length) {
                    ForEach(SmartList.Length.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Only Videos Not Watched", isOn: $list.unwatchedOnly)
                Toggle("Only Videos With No Summary Yet", isOn: $list.withoutSummary)
            }
            let topics = VideoDigester.topicCounts(in: model.readVideos.videos, digests: model.digests)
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
                Button("Save") {
                    var saved = list
                    if saved.name.trimmingCharacters(in: .whitespaces).isEmpty { saved.name = saved.criteria }
                    model.library.save(smartList: saved)
                    dismiss()
                }
            }
        }
        .navigationTitle(list.name.isEmpty ? "New Smart List" : list.name)
        .task { await model.reloadReadVideos() }
    }
}
