import SwiftUI

/// The page's colour. The names and shades of the iPhone's dark themes; a television has no light ones.
enum TVPageTheme: String, CaseIterable, Identifiable {
    case dark, charcoal, warmGraphite, softUmber, cocoa, emberAsh

    var id: Self { self }
    var title: String {
        switch self {
        case .dark: "Dark"
        case .charcoal: "Charcoal"
        case .warmGraphite: "Warm Graphite"
        case .softUmber: "Soft Umber"
        case .cocoa: "Cocoa"
        case .emberAsh: "Ember Ash"
        }
    }
    var page: Color {
        switch self {
        case .dark: .black
        case .charcoal: Color(rgb: 0x1E1F22)
        case .warmGraphite: Color(rgb: 0x211F1E)
        case .softUmber: Color(rgb: 0x241F1B)
        case .cocoa: Color(rgb: 0x2A2420)
        case .emberAsh: Color(rgb: 0x1F1B19)
        }
    }
}

/// The colour of the focused button and of highlights: the iPhone's soft accents in their dark shades,
/// each light enough for the dark text the system puts on it.
enum TVAccent: String, CaseIterable, Identifiable {
    case cream, lace, bubblegum, balletSlipper, sage, pistachio, arctic, sapphire, spruce, peacock

    var id: Self { self }
    var title: String { self == .balletSlipper ? "Ballet Slipper" : rawValue.capitalized }
    var color: Color {
        switch self {
        case .cream: Color(rgb: 0xEADCCB)
        case .lace: Color(rgb: 0xFFEDD1)
        case .bubblegum: Color(rgb: 0xFDC1B4)
        case .balletSlipper: Color(rgb: 0xFE9179)
        case .sage: Color(rgb: 0xCFB97E)
        case .pistachio: Color(rgb: 0xB89D47)
        case .arctic: Color(rgb: 0xBCDDDC)
        case .sapphire: Color(rgb: 0x72B0AB)
        case .spruce: Color(rgb: 0x6FA39B)
        case .peacock: Color(rgb: 0x3E9C86)
        }
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

/// Fills the screen with the chosen theme's colour.
struct TVPageBackground: View {
    @Environment(TVModel.self) private var model

    var body: some View { model.pageTheme.page.ignoresSafeArea() }
}

/// Settings, Look: the page and the accent as swatches; choosing one changes the app at once.
struct TVLookView: View {
    @Environment(TVModel.self) private var model

    private let columns = Array(repeating: GridItem(.fixed(230), spacing: 40, alignment: .top), count: 6)

    var body: some View {
        TVScrollPage(title: "Look") {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                Section {
                    ForEach(TVPageTheme.allCases) { theme in
                        swatch(theme.title, theme.page, isChosen: model.pageTheme == theme) { model.pageTheme = theme }
                    }
                } header: { heading("Theme") }
                Section {
                    ForEach(TVAccent.allCases) { accent in
                        swatch(accent.title, accent.color, isChosen: model.accent == accent, markColor: .black) { model.accent = accent }
                    }
                } header: { heading("Accent") }
            }
            .padding(.horizontal, 60).padding(.vertical, 30)
        }
        .background(TVPageBackground())
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.tv(.title3)).fontWeight(.semibold)
            .padding(.top, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private func swatch(_ title: String, _ color: Color, isChosen: Bool, markColor: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(color)
                .overlay { Circle().strokeBorder(.white.opacity(0.25), lineWidth: 2) }
                .overlay { if isChosen { Image(systemName: "checkmark").font(.tv(.title3)).fontWeight(.bold).foregroundStyle(markColor) } }
                .frame(width: 150, height: 150)
                .hoverEffect(.highlight)
            Text(title).font(.tv(.caption)).lineLimit(1).frame(width: 220)
        }
        .buttonStyle(.borderless)
        .buttonBorderShape(.circle)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
