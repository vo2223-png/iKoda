import KodaCore
import SwiftUI

/// How a list of videos with summaries is ordered; the first is the list's own order.
enum DigestOrder: String, CaseIterable, Identifiable {
    case original, title, topic

    var id: Self { self }

    func label(original: String) -> String {
        switch self {
        case .original: original
        case .title: "Title"
        case .topic: "Group by Topic"
        }
    }
}

/// A run of videos under one heading (none when the list isn't grouped).
struct DigestSection: Identifiable {
    var title: String
    var videos: [Video]
    var id: String { title }
}

/// How one list of videos is ordered and narrowed.
struct DigestListOptions: Equatable {
    var order = DigestOrder.original
    var filter = DigestFilter()

    func sections(_ videos: [Video], digests: [String: VideoDigest]) -> [DigestSection] {
        let shown = filter.apply(to: videos, digests: digests)
        switch order {
        case .original:
            return [DigestSection(title: "", videos: shown)]
        case .title:
            return [DigestSection(title: "", videos: shown.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })]
        case .topic:
            return VideoDigester.grouped(shown, digests: digests).map {
                DigestSection(title: "\($0.topic ?? "Not Summarized") · \($0.videos.count)", videos: $0.videos)
            }
        }
    }
}

/// The sort button of a list with summaries: its order, summarizing what has none, and asking
/// about the videos it shows.
struct DigestMenu: View {
    @Binding var options: DigestListOptions
    /// What the list's own order is called ("Date Saved").
    let originalTitle: String
    /// What the list is called, for the question put to it.
    let scope: String
    let videos: [Video]
    @Binding var confirming: [Video]?
    @Environment(AppModel.self) private var app

    var body: some View {
        let ready = app.digests.ready(in: videos)
        let rewritable = app.digests.rewritable(in: videos)
        let shown = options.filter.apply(to: videos, digests: app.digests.digests)
        let asks = app.canAskVideos && !shown.isEmpty
        Menu {
            Picker("Order", selection: $options.order) {
                ForEach(DigestOrder.allCases) { Text($0.label(original: originalTitle)).tag($0) }
            }
            Divider()
            Picker("Summary Detail", selection: Bindable(app.settings).digestDetail) {
                ForEach(DigestDetail.allCases) { Text($0.title).tag($0) }
            }
            if !ready.isEmpty {
                Button("Summarize \(ready.count) More", systemImage: "sparkles") { confirming = ready }
            }
            if !rewritable.isEmpty {
                Button("Rewrite \(rewritable.count) Summaries", systemImage: "arrow.triangle.2.circlepath") { confirming = rewritable }
            }
            if asks { Divider() }
            if asks {
                Button("Ask About \(options.filter.topic ?? scope)…", systemImage: "apple.intelligence") {
                    app.libraryAsk = LibraryAskRequest(question: "", scope: .init(title: options.filter.topic ?? scope, ids: Set(shown.map(\.id))))
                }
            }
            if let topic = options.filter.topic, let notes = app.notes(topic: topic, in: shown) {
                ShareLink(item: notes, subject: Text(topic)) { Label("Export \(topic) Notes", systemImage: "note.text") }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .menuIndicator(.hidden)
    }
}

/// A row of menus under a list's title that narrow it to a subject or a length. It appears once
/// the list has a summary to go by.
struct DigestFilterBar: View {
    @Binding var options: DigestListOptions
    let videos: [Video]
    @Environment(AppModel.self) private var app

    var body: some View {
        let digests = app.digests.digests
        if !digests.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    Picker("Topic", selection: $options.filter.topic) {
                        Text("All Topics").tag(String?.none)
                        Divider()
                        ForEach(VideoDigester.topicCounts(in: videos, digests: digests), id: \.topic) {
                            Text("\($0.topic) · \($0.count)").tag(Optional($0.topic))
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    Picker("Length", selection: $options.filter.length) {
                        Text("Any Length").tag(DigestFilter.Length?.none)
                        Divider()
                        ForEach(DigestFilter.Length.allCases, id: \.self) { Text(Self.title($0)).tag(Optional($0)) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    Picker("Time", selection: $options.filter.maxMinutes) {
                        Text("Any Time").tag(Int?.none)
                        Divider()
                        ForEach([10, 20, 30, 45, 60], id: \.self) { Text("I Have \($0) Minutes").tag(Optional($0)) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    if !options.filter.isEmpty {
                        Button("Clear Filters") { options.filter = DigestFilter() }.buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, VideoMetrics.side)
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
        }
    }

    static func title(_ length: DigestFilter.Length) -> String {
        switch length {
        case .short: "Under 15 Minutes"
        case .medium: "15–45 Minutes"
        case .long: "Over 45 Minutes"
        }
    }
}

/// What a list shows when its filters leave nothing.
struct DigestNoMatches: View {
    @Binding var options: DigestListOptions

    var body: some View {
        ContentUnavailableView {
            Label("No Matches", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("No video here fits the filters.")
        } actions: {
            Button("Clear Filters") { options.filter = DigestFilter() }.buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }
}

private struct SummarizeConfirmation: ViewModifier {
    @Binding var confirming: [Video]?
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.confirmationDialog("Summarize \(confirming?.count ?? 0) video\(confirming?.count == 1 ? "" : "s")?",
                                   isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                   titleVisibility: .visible, presenting: confirming) { videos in
            Button("Summarize") { app.digests.summarize(videos, app: app) }
        } message: { _ in
            let provider = app.settings.aiProvider
            Text(provider.isCloud ? "Their transcripts are sent to \(provider.title), which may count against your plan."
                                  : "\(provider.title) reads their transcripts on this device.")
        }
    }
}

private struct DigestsLoaded: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.task(id: app.library.directory) { await app.digests.load(app.library.directory) }
    }
}

extension View {
    /// Asks, naming who reads the transcripts, before the videos are summarized.
    func summarizeConfirmation(_ confirming: Binding<[Video]?>) -> some View {
        modifier(SummarizeConfirmation(confirming: confirming))
    }

    /// Reads the summaries kept for this profile, again when it changes or the history is cleared.
    func digestsLoaded() -> some View {
        modifier(DigestsLoaded())
    }
}
