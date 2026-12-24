import KodaCore
import TVServices

/// The Apple TV home screen's Top Shelf while Koda is on the top row: what the favorite channels
/// posted and the videos left unfinished, as large cards. Selecting one opens Koda and plays it from
/// where it was left.
final class ContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        let feed = TopShelfFeed.read()
        let sections = [("New from Your Favorites", feed.fresh ?? []), ("Continue Watching", feed.items)]
            .filter { !$0.1.isEmpty }
            .map { section($0.0, $0.1) }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }

    private func section(_ title: String, _ items: [TopShelfFeed.Item]) -> TVTopShelfItemCollection<TVTopShelfSectionedItem> {
        let cards = items.map { item -> TVTopShelfSectionedItem in
            let card = TVTopShelfSectionedItem(identifier: item.id)
            card.title = item.title
            card.imageShape = .hdtv
            card.setImageURL(item.image, for: [.screenScale1x, .screenScale2x])
            if item.fraction > 0 { card.playbackProgress = item.fraction }
            let open = TVTopShelfAction(url: TopShelfFeed.link(videoID: item.id, start: item.start))
            card.playAction = open
            card.displayAction = open
            return card
        }
        let shelf = TVTopShelfItemCollection(items: cards)
        shelf.title = title
        return shelf
    }
}
