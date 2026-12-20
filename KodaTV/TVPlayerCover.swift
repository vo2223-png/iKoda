import SwiftUI

extension View {
    /// Presents the player over this view when a card asks to play. A video's page is itself shown over
    /// the tabs, so the one on top presents it: the page when it is open, otherwise the tabs.
    func tvPlayer(inPage: Bool) -> some View {
        modifier(TVPlayerCover(inPage: inPage))
    }
}

private struct TVPlayerCover: ViewModifier {
    let inPage: Bool
    @Environment(TVModel.self) private var model

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding(
            get: { (model.pageVideo != nil) == inPage ? model.playRequest : nil },
            set: { if $0 == nil { model.playRequest = nil } }
        )) { TVPlayerScreen(request: $0).id($0.id) }
    }
}
