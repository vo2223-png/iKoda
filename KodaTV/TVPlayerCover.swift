import KodaCore
import SwiftUI

extension View {
    /// Presents the player over this view when a card asks to play. A video's page is itself shown over
    /// the tabs, so the one on top presents it: the page when it is open, otherwise the tabs.
    func tvPlayer(on layer: TVModel.Layer) -> some View {
        modifier(TVPlayerCover(layer: layer))
    }

    /// Presents a video's page over this view: the tabs, or what Search opened over them.
    func tvVideoPage(on layer: TVModel.Layer) -> some View {
        modifier(TVVideoPageCover(layer: layer))
    }
}

private struct TVPlayerCover: ViewModifier {
    let layer: TVModel.Layer
    @Environment(TVModel.self) private var model

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding(
            get: { model.topLayer == layer ? model.playRequest : nil },
            set: { if $0 == nil { model.playRequest = nil } }
        ), onDismiss: model.showChannelAfterPlayer) { TVPlayerScreen(request: $0).id($0.id) }
    }
}

private struct TVVideoPageCover: ViewModifier {
    let layer: TVModel.Layer
    @Environment(TVModel.self) private var model

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding(
            get: { model.baseLayer == layer ? model.pageVideo : nil },
            set: { if $0 == nil { model.pageVideo = nil } }
        )) { video in
            NavigationStack { TVVideoPage(video: video) }
                .id(video.id)
                .background(TVPageBackground())
                .tvPlayer(on: .page)
                .fullScreenCover(item: Bindable(model).pageScreen) { TVPageScreenView(screen: $0).tvPlayer(on: .pageScreen) }
        }
    }
}
