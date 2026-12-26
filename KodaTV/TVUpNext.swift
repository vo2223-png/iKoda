import KodaCore
import SwiftUI

/// At the end of a video: the next one, which starts by itself after a few seconds. The remote's Back,
/// or Not Now, stays with the video that ended.
struct TVUpNext: View {
    let video: Video
    let play: () -> Void
    let cancel: () -> Void
    @State private var seconds = 8

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            TVThumbnail(video: video).frame(width: 420)
            VStack(alignment: .leading, spacing: 14) {
                Text("Up next in \(seconds)").font(.tv(.callout)).monospacedDigit().foregroundStyle(.secondary)
                    .contentTransition(.numericText(countsDown: true))
                Text(video.title).font(.tv(.headline, bold: true)).lineLimit(2)
                if !video.byline.isEmpty { Text(video.byline).font(.tv(.caption)).foregroundStyle(.secondary).lineLimit(1) }
                HStack(spacing: 24) {
                    Button("Play Now", systemImage: "play.fill", action: play)
                    Button("Not Now", action: cancel)
                }
                .font(.tv(.callout))
                .padding(.top, 8)
            }
            .frame(width: 620, alignment: .leading)
        }
        .padding(40)
        .glassEffect(.regular.tint(.black.opacity(0.4)), in: .rect(cornerRadius: 44))
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onExitCommand(perform: cancel)
        .task {
            while seconds > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation(.smooth) { seconds -= 1 }
            }
            play()
        }
    }
}
