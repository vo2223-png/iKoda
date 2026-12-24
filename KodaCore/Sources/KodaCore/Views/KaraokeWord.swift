import SwiftUI

/// One word: unsung it is dim; as it is sung the bright copy is revealed from the
/// left edge with a soft front, so the fill moves through the word with the voice.
/// The video transcript lights its spoken words with it too.
public struct KaraokeWord: View {
    let word: LyricWord
    let time: TimeInterval
    let font: Font
    var lift: CGFloat
    var swells: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(word: LyricWord, time: TimeInterval, font: Font, lift: CGFloat, swells: Bool) {
        self.word = word
        self.time = time
        self.font = font
        self.lift = lift
        self.swells = swells
    }

    /// How long a word takes to rise, in seconds; it keeps rising after the next word starts, so a line moves as a ripple.
    private static let riseDuration: TimeInterval = 0.65
    /// Notes held longer than this start to swell, fully by twice as long.
    private static let sustainStart: TimeInterval = 0.9

    public var body: some View {
        let fill = min(1, max(0, (time - word.start) / word.duration))
        let rise = min(1, max(0, (time - word.start) / Self.riseDuration))
        // Ease out: quick at first, settling gently.
        let eased = 1 - pow(1 - rise, 3)
        let sustainStrength = swells ? min(1, max(0, (word.duration - Self.sustainStart) / Self.sustainStart)) : 0
        let sustain = sustainStrength * sin(.pi * fill)

        Text(word.text)
            .font(font)
            .foregroundStyle(Color.primary.opacity(0.38))
            .fixedSize()
            .overlay {
                Text(word.text)
                    .font(font)
                    .foregroundStyle(Color.primary)
                    .fixedSize()
                    .mask { FillMask(progress: fill) }
            }
            // A glow only on dark colours; on a light page it would be a grey smudge.
            .shadow(color: .white.opacity(colorScheme == .dark ? 0.55 * sustain : 0), radius: 12 * sustain)
            .scaleEffect(1 + 0.045 * sustain, anchor: .bottom)
            .offset(y: -lift * eased)
    }
}

/// Opaque up to `progress` across the width, with a soft front edge.
private struct FillMask: View {
    let progress: Double
    private static let feather = 0.35

    var body: some View {
        // The front runs from -feather to 1 so the word is fully clear at 0 and fully filled at 1.
        let front = progress * (1 + Self.feather)
        LinearGradient(stops: [.init(color: .black, location: max(0, front - Self.feather)),
                               .init(color: .clear, location: min(1, max(front, 0.0001)))],
                       startPoint: .leading, endPoint: .trailing)
    }
}

/// Whether a space follows a word in a `WordFlow`; false between syllables of one word.
nonisolated public struct SpaceAfter: LayoutValueKey {
    public static let defaultValue = true
}

/// Words set left to right and wrapped like text, so a line breaks the same way
/// whether it is being sung or resting.
public struct WordFlow: Layout {
    public var alignment: HorizontalAlignment = .leading
    /// The width of a space in the lyric font; a quarter of its size.
    public var spacing: CGFloat
    public var lineSpacing: CGFloat

    public init(alignment: HorizontalAlignment = .leading, spacing: CGFloat, lineSpacing: CGFloat = 2) {
        self.alignment = alignment
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x: CGFloat
            switch alignment {
            case .trailing: x = bounds.maxX - row.width
            case .center: x = bounds.midX - row.width / 2
            default: x = bounds.minX
            }
            for item in row.items {
                // Placed at its own size: proposing exactly the measured width can truncate a word to "…".
                subviews[item.index].place(at: CGPoint(x: x, y: y + row.height - item.size.height), proposal: .unspecified)
                x += item.size.width + item.gap
            }
            y += row.height + lineSpacing
        }
    }

    private struct Item { var index: Int; var size: CGSize; var gap: CGFloat }
    private struct Row { var items: [Item] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    /// Breaks only where there is a space, so a word split into syllables never wraps mid-word.
    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        // Group syllables into whole words first.
        var words: [[Item]] = [[]]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let joins = !subviews[index][SpaceAfter.self]
            words[words.count - 1].append(Item(index: index, size: size, gap: joins ? 0 : spacing))
            if !joins { words.append([]) }
        }
        var rows: [Row] = [Row()]
        func place(_ word: [Item]) {
            let wordWidth = word.dropLast().reduce(0) { $0 + $1.size.width + $1.gap } + (word.last?.size.width ?? 0)
            let current = rows[rows.count - 1]
            let needed = current.items.isEmpty ? wordWidth : current.width + (current.items.last?.gap ?? 0) + wordWidth
            if needed > width, !current.items.isEmpty { rows.append(Row()) }
            var row = rows[rows.count - 1]
            if let last = row.items.last { row.width += last.gap }
            for item in word {
                row.items.append(item)
                row.width += item.size.width + (item.index == word.last?.index ? 0 : item.gap)
                row.height = max(row.height, item.size.height)
            }
            rows[rows.count - 1] = row
        }
        for word in words where !word.isEmpty {
            let wordWidth = word.dropLast().reduce(0) { $0 + $1.size.width + $1.gap } + (word.last?.size.width ?? 0)
            // Japanese and Chinese have no spaces, so a whole line can be one "word": wider than
            // the line, it breaks between its syllables, as those languages break anywhere.
            if wordWidth > width, word.count > 1 {
                for item in word { place([item]) }
            } else {
                place(word)
            }
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

nonisolated public extension TranscriptParagraph {
    /// The passage's words with a length each, for lighting them as they are said. Speech has only
    /// start times: a word lasts until the next begins, never more than a second, so a pause after
    /// it doesn't drag its fill.
    var timedWords: [LyricWord] {
        words.indices.map { index in
            let word = words[index]
            let next = index + 1 < words.count ? words[index + 1].start : end
            return LyricWord(text: word.text, start: word.start, end: min(max(next, word.start), word.start + 1))
        }
    }
}
