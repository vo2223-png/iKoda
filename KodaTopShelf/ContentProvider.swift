import KodaCore
import TVServices

/// The Apple TV home screen's Top Shelf while Koda is on the top row: the videos left unfinished, as
/// large cards. Selecting one opens Koda and resumes it where it was left.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        let feed = TopShelfFeed.read()
        guard !feed.items.isEmpty else { return nil }
        let cards = feed.items.map { item -> TVTopShelfSectionedItem in
            let card = TVTopShelfSectionedItem(identifier: item.id)
            card.title = item.title
            card.imageShape = .hdtv
            card.setImageURL(item.image, for: [.screenScale1x, .screenScale2x])
            card.playbackProgress = item.fraction
            let open = TVTopShelfAction(url: TopShelfFeed.link(videoID: item.id, start: item.start))
            card.playAction = open
            card.displayAction = open
            return card
        }
        let shelf = TVTopShelfItemCollection(items: cards)
        shelf.title = "Continue Watching"
        return TVTopShelfSectionedContent(sections: [shelf])
    }
}
