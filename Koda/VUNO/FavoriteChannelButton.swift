import KodaCore
import SwiftUI

/// The long-press (and right-click) item that stars a channel or takes the star off. Starred
/// channels lead the Channels page and the Mac sidebar.
struct FavoriteChannelButton: View {
    @Environment(Library.self) private var library
    let id: String

    var body: some View {
        let isFavorite = library.isFavoriteChannel(id)
        Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "star.slash" : "star") {
            withAnimation(.smooth) { library.toggleFavoriteChannel(id) }
        }
    }
}
