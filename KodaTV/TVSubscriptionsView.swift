import KodaCore
import SwiftUI

/// The newest videos from the channels the active profile's YouTube account follows.
struct TVSubscriptionsView: View {
    @Environment(TVModel.self) private var model
    @State private var videos: [Video] = []
    @State private var failure: String?
    @State private var isLoading = true

    private let columns = Array(repeating: GridItem(.fixed(TVTheme.cardWidth), spacing: 40, alignment: .top), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView {
                if videos.isEmpty {
                    TVStatus(message: isLoading ? nil : failure ?? "No new videos from your subscriptions.") { Task { await load() } }
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                        ForEach(videos) { TVVideoCard(video: $0) }
                    }
                    .padding(.horizontal, 60).padding(.vertical, 30)
                }
            }
            .navigationDestination(for: Video.self) { TVVideoPage(video: $0) }
        }
        .task(id: model.roster.activeID) { await load() }
    }

    private func load() async {
        isLoading = true
        failure = nil
        videos = []
        defer { isLoading = false }
        do {
            videos = try await model.music.videoSubscriptions().videos
        } catch MusicError.signedOut {
            failure = "This YouTube sign-in has ended. Sign in again on your iPhone, then pair again."
        } catch {
            failure = error.localizedDescription
        }
    }
}
