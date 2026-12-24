import SwiftUI

extension View {
    /// Presents the player over this view when a card asks to play. A video's page is itself shown over
    /// the tabs, so the one on top presents it: the page when it is open, otherwise the tabs.
    func tvPlayer(on layer: TVModel.Layer) -> some View {
        modifier(TVPlayerCover(layer: layer))
    }
}

private struct TVPlayerCover: ViewModifier {
    let layer: TVModel.Layer
    @Environment(TVModel.self) private var model

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding(
            get: { model.topLayer == layer ? model.playRequest : nil },
            set: { if $0 == nil { model.playRequest = nil } }
        )) { TVPlayerScreen(request: $0).id($0.id) }
    }
}
