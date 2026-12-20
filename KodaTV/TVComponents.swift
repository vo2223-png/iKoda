import KodaCore
import SwiftUI

enum TVTheme {
    /// The Soft Umber page, the same warm charcoal as the iPhone's theme of that name.
    static let page = Color(red: 0x24 / 255, green: 0x1F / 255, blue: 0x1B / 255)
    static let lace = Color(red: 0xEA / 255, green: 0xDC / 255, blue: 0xCB / 255)
    static let cardWidth: CGFloat = 400
}

/// "5:07" or "1:05:07".
func clock(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

/// A video's picture with its length and, when it was watched here, how far it got.
struct TVThumbnail: View {
    let video: Video
    var fraction: Double?
    var summary: Summary?

    /// Where a video stands with its summary, shown in the picture's corner.
    enum Summary { case writing, kept }

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: video.thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        AsyncImage(url: video.fallbackThumbnailURL) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
                    default:
                        Color.white.opacity(0.08)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let duration = video.duration, !video.isLive {
                    Text(clock(duration))
                        .font(.caption2).fontWeight(.medium)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.65), in: .rect(cornerRadius: 5))
                        .padding(8)
                }
            }
            .overlay(alignment: .topLeading) {
                if let summary {
                    Group {
                        switch summary {
                        case .writing: ProgressView().controlSize(.small)
                        case .kept: Image(systemName: "sparkles").font(.caption).fontWeight(.semibold)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.65), in: .circle)
                    .padding(8)
                }
            }
            .overlay(alignment: .bottom) {
                if let fraction {
                    GeometryReader { proxy in
                        Rectangle().fill(.white.opacity(0.25))
                            .overlay(alignment: .leading) { Rectangle().fill(Color(red: 0.88, green: 0.35, blue: 0.27)).frame(width: proxy.size.width * fraction) }
                    }
                    .frame(height: 5)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A video as a card the remote can focus; selecting it plays the video, and holding Select offers
/// its page and a summary.
struct TVVideoCard: View {
    let video: Video
    var caption: String?
    @Environment(TVModel.self) private var model

    var body: some View {
        Button {
            model.playRequest = TVPlayRequest(video: video, start: model.resumePoint(of: video) ?? 0)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                TVThumbnail(video: video, fraction: model.fraction(of: video), summary: summaryState)
                VStack(alignment: .leading, spacing: 6) {
                    Text(video.title)
                        .font(.callout).fontWeight(.medium)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    Text(caption ?? video.byline)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            .frame(width: TVTheme.cardWidth, alignment: .leading)
        }
        .buttonStyle(.card)
        .contextMenu {
            if let resume = model.resumePoint(of: video) {
                Button("Resume \(clock(resume))", systemImage: "play.fill") {
                    model.playRequest = TVPlayRequest(video: video, start: resume)
                }
                Button("Play from Start", systemImage: "arrow.counterclockwise") {
                    model.playRequest = TVPlayRequest(video: video)
                }
            }
            if model.pageVideo == nil {
                Button("Open Video Page", systemImage: "text.alignleft") { model.pageVideo = video }
            }
            Button(model.digests[video.id] == nil ? "Summarize" : "Write Summary Again", systemImage: "sparkles") {
                if model.activeProvider == nil {
                    model.summaryNotice = .init(title: video.title, message: TVModel.SummaryFailure.noProvider.errorDescription ?? "")
                } else {
                    model.summarizeInBackground(video)
                }
            }
            .disabled(model.summarizing.contains(video.id))
        }
    }

    private var summaryState: TVThumbnail.Summary? {
        if model.summarizing.contains(video.id) { .writing } else if model.digests[video.id] != nil { .kept } else { nil }
    }
}

/// A titled row of cards that scrolls sideways.
struct TVShelfRow: View {
    let title: String
    let videos: [Video]
    var captions: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.title3).fontWeight(.semibold).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(videos) { TVVideoCard(video: $0, caption: captions[$0.id]) }
                }
                .padding(.vertical, 30).padding(.horizontal, 8)
            }
            .scrollClipDisabled()
        }
    }
}

/// What a screen shows while it loads, and when that fails.
struct TVStatus: View {
    let message: String?
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 24) {
            if let message {
                Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let retry { Button("Try Again", action: retry) }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 400)
    }
}
