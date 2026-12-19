import Charts
import KodaCore
import SwiftUI

/// Where watching time went: the total, the last thirty days, and the topics and channels it went to.
struct VideoInsightsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library

    var body: some View {
        let insights = VideoInsights.make(watched: library.watched, progress: library.videoProgress, digests: app.digests.digests)
        let backlog = max(0, app.readVideos.videos.count - Set(library.watched.map(\.id)).intersection(app.readVideos.videos.map(\.id)).count)
        Group {
            if Platform.isMac {
                MacPage {
                    MacPageTitle(title: "Insights", subtitle: "\(insights.videosWatched) videos watched") { NotesFolderMenu() }
                    content(insights, backlog: backlog)
                }
            } else {
                ScrollView { content(insights, backlog: backlog).padding(.vertical, 12) }
                    .toolbar { ToolbarItem { NotesFolderMenu() } }
            }
        }
        .navigationTitle("Insights")
        .task { await app.readVideos.reload(library: library) }
        .digestsLoaded()
    }

    @ViewBuilder
    private func content(_ insights: VideoInsights, backlog: Int) -> some View {
        if insights.videosWatched == 0 {
            ContentUnavailableView("Nothing to Count Yet", systemImage: "chart.bar",
                                   description: Text("Watch a few videos and this shows where the time went."))
                .frame(maxWidth: .infinity, minHeight: 320)
        } else {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .top, spacing: 28) {
                    figure(Self.format(insights.totalSeconds), "watched in all")
                    if insights.recentSeconds > 0 { figure(Self.format(insights.recentSeconds), "in the last 30 days") }
                }
                if !insights.topics.isEmpty {
                    bars("By Topic", insights.topics,
                         note: insights.withoutTopic > 0 ? "\(insights.withoutTopic) watched videos have no summary yet, so no topic." : nil)
                }
                if !insights.channels.isEmpty { bars("Most Watched Channels", insights.channels, note: nil) }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your Backlog").font(.scaled(.headline))
                    Text(backlogText(backlog))
                        .font(.scaled(.subheadline)).foregroundStyle(.secondary)
                }
                if let result = app.notesFolder.result { Text(result).font(.scaled(.footnote)).foregroundStyle(.secondary) }
                Text("Time is how far each video was played. The last 30 days only counts videos Koda dated while you watched them.")
                    .font(.scaled(.caption)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, VideoMetrics.side)
        }
    }

    private func backlogText(_ backlog: Int) -> String {
        var text = backlog == 1 ? "1 video Koda has read is not watched yet" : "\(backlog) videos Koda has read are not watched yet"
        if !library.setAside.isEmpty { text += ", and \(library.setAside.count) \(library.setAside.count == 1 ? "is" : "are") set aside" }
        return text + "."
    }

    private func figure(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.scaled(.largeTitle).weight(.semibold)).foregroundStyle(.tint)
            Text(caption).font(.scaled(.footnote)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func bars(_ title: String, _ shares: [VideoInsights.Share], note: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.scaled(.headline))
            Chart(shares) { share in
                BarMark(x: .value("Hours", share.seconds / 3600), y: .value("Name", share.name))
                    .foregroundStyle(.tint)
                    .cornerRadius(5)
                    .annotation(position: .trailing) {
                        Text(Self.format(share.seconds)).font(.scaled(.caption).monospacedDigit()).foregroundStyle(.secondary)
                    }
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.scaled(.footnote)) } }
            .chartXScale(range: .plotDimension(endPadding: 56))
            .frame(height: CGFloat(shares.count) * 38 + 4)
            if let note { Text(note).font(.scaled(.caption)).foregroundStyle(.tertiary) }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: max(60, seconds)) ?? ""
    }
}
