import Charts
import KodaCore
import SwiftUI

/// Everything watched, the latest first.
struct TVHistoryPage: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        TVScrollPage(title: "History") {
            if model.library.watched.isEmpty {
                TVEmptyPage(message: "Your history is empty.")
            } else {
                TVVideoGrid(videos: model.library.watched,
                            removal: TVRemoval(hint: "Select a video to take it out of your history.") { model.library.removeWatched($0.id) })
            }
        }
    }
}

/// Videos put out of the way of Watch Later and the smart lists.
struct TVSetAsidePage: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        TVScrollPage(title: "Set Aside") {
            if model.library.setAside.isEmpty {
                TVEmptyPage(message: "Nothing is set aside. Save, on a video's page, puts one here.")
            } else {
                TVVideoGrid(videos: model.library.setAside.map(\.video),
                            removal: TVRemoval(title: "Put Back", hint: "Select a video to put it back.", symbol: "arrow.uturn.backward.circle") {
                                model.library.restore(setAside: $0.id)
                            })
            }
        }
    }
}

/// The watch history brought in from YouTube on the iPhone, by month.
struct TVEarlierPage: View {
    let archive: HistoryArchive
    @State private var query = ""
    @State private var months: [HistoryArchive.Month] = []

    var body: some View {
        TVScrollPage(title: "Earlier on YouTube") {
            LazyVGrid(columns: TVVideoGrid.columns, alignment: .leading, spacing: 40) {
                Section {
                    if months.isEmpty, !query.isEmpty { Text("Nothing found for “\(query)”.").foregroundStyle(.secondary).fixedSize() }
                } header: {
                    TextField("Search titles and channels", text: $query)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .focusSection()
                }
                ForEach(months) { month in
                    Section {
                        ForEach(month.entries) { TVVideoCard(video: $0.video) }
                    } header: {
                        Text(month.title).font(.tv(.title3)).fontWeight(.semibold)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .padding(.horizontal, 60).padding(.vertical, 30)
        }
        .task(id: query) {
            let archive = archive, text = query
            // Years of history: sorted into months off the main thread.
            let found = await Task.detached(priority: .userInitiated) { HistoryArchive.months(of: archive.entries(matching: text)) }.value
            if !Task.isCancelled { months = found }
        }
    }
}

/// Where watching time went. It fits the screen; its two charts take the focus, so Back returns here.
struct TVInsightsPage: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let library = model.library
        let insights = VideoInsights.make(watched: library.watched, progress: model.tvProgress.positions, digests: model.digests)
        VStack(alignment: .leading, spacing: 40) {
            HStack(alignment: .top, spacing: 80) {
                figure(VideoInsights.format(insights.totalSeconds), "watched in all")
                if insights.recentSeconds > 0 { figure(VideoInsights.format(insights.recentSeconds), "in the last 30 days") }
                figure("\(insights.videosWatched)", insights.videosWatched == 1 ? "video" : "videos")
            }
            HStack(alignment: .top, spacing: 40) {
                TVInsightsChart(title: "Most Watched Channels", shares: insights.channels, note: nil)
                TVInsightsChart(title: "By Topic", shares: insights.topics,
                                note: insights.withoutTopic > 0 ? "\(insights.withoutTopic) watched \(insights.withoutTopic == 1 ? "video has" : "videos have") no summary yet, so no topic." : nil)
            }
            Text("Time is how far each video was played. The last 30 days only counts videos Koda dated while you watched them.")
                .font(.tv(.caption)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 60).padding(.top, 30)
        .navigationTitle("Insights")
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.tv(.title2)).fontWeight(.semibold).foregroundStyle(model.accent.color)
            Text(caption).font(.tv(.callout)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TVInsightsChart: View {
    let title: String
    let shares: [VideoInsights.Share]
    let note: String?
    @Environment(TVModel.self) private var model
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(title).font(.tv(.headline, bold: true))
            if !shares.isEmpty {
                Chart(shares) { share in
                    BarMark(x: .value("Hours", share.seconds / 3600), y: .value("Name", share.name), height: 30)
                        .foregroundStyle(model.accent.color)
                        .cornerRadius(8)
                        .annotation(position: .trailing) {
                            Text(VideoInsights.format(share.seconds)).font(.tv(.caption)).monospacedDigit().foregroundStyle(.secondary)
                        }
                }
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.tv(.caption)) } }
                .chartXScale(range: .plotDimension(endPadding: 130))
                .frame(height: CGFloat(shares.count) * 64)
            }
            if let note { Text(note).font(.tv(.caption)).foregroundStyle(.secondary) }
        }
        .padding(32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(isFocused ? 0.12 : 0.05), in: .rect(cornerRadius: 28))
        .focusable()
        .focused($isFocused)
        .animation(.smooth(duration: 0.2), value: isFocused)
    }
}
