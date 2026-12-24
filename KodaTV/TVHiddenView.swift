import KodaCore
import SwiftUI

/// Not Interested on a video's page: this video, or everything from its channel, stops being suggested
/// on Home and in Up Next. Once hidden, the same button brings it back.
struct TVNotInterestedButton: View {
    let video: Video
    @Environment(TVModel.self) private var model
    @State private var choosing = false

    var body: some View {
        let library = model.library
        let isHidden = library.isHidden(video)
        Button {
            if isHidden {
                library.unhide(video)
                if let channel = video.channel, library.isHidden(channel: channel) { library.unhide(channel: channel) }
            } else {
                choosing = true
            }
        } label: {
            Label(isHidden ? "Suggest Again" : "Not Interested", systemImage: isHidden ? "hand.thumbsup" : "hand.thumbsdown")
                .lineLimit(1).fixedSize()
        }
        .tvDialogs {
            $0.confirmationDialog("Not Interested", isPresented: $choosing, titleVisibility: .visible) {
                Button("This Video") { library.hide(video) }
                if let channel = video.channel { Button("Videos from \(channel.name)") { library.hide(channel: channel) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It stays out of Home and Up Next. Settings lists what you hid.")
            }
        }
    }
}

/// The channels and videos kept out of the suggestions; choosing one suggests it again.
struct TVHiddenView: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let hidden = model.library.notInterested
        Group {
            if hidden.channels.isEmpty, hidden.videos.isEmpty {
                TVEmptyPage(message: "Nothing is hidden. Not Interested, on a video's page, keeps a video or its channel out of Home and Up Next.")
            } else {
                List {
                    if !hidden.channels.isEmpty {
                        Section("Channels") {
                            ForEach(hidden.channels, id: \.self) { channel in
                                row(channel.name) { model.library.unhide(channel: channel) }
                            }
                        }
                    }
                    if !hidden.videos.isEmpty {
                        Section("Videos") {
                            ForEach(hidden.videos) { video in
                                row(video.title) { model.library.unhide(video) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Not Interested")
    }

    private func row(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LabeledContent { Text("Suggest Again") } label: { Text(title).lineLimit(1) }
        }
    }
}
