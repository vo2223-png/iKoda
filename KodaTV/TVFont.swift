import CoreText
import SwiftUI
import UIKit

/// Bear Sans on the Apple TV: the same files as the iPhone app, with each text style keeping its tvOS size.
enum TVFont {
    /// Makes the bundled faces usable by name, once, before the first view is drawn.
    static func register() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: nil)?.filter { $0.lastPathComponent.hasPrefix("BearSansUI") } ?? []
        CTFontManagerRegisterFontsForURLs(urls as CFArray, .process, nil)
    }

    static func font(_ style: Font.TextStyle, bold: Bool = false) -> Font {
        .custom(bold ? "BearSansUI-Bold" : "BearSansUI-Regular", size: pointSize(style), relativeTo: style)
    }

    private static func pointSize(_ style: Font.TextStyle) -> CGFloat {
        let uiStyle: UIFont.TextStyle
        switch style {
        case .largeTitle: uiStyle = .title1
        case .title: uiStyle = .title1
        case .title2: uiStyle = .title2
        case .title3: uiStyle = .title3
        case .headline: uiStyle = .headline
        case .subheadline: uiStyle = .subheadline
        case .callout: uiStyle = .callout
        case .footnote: uiStyle = .footnote
        case .caption: uiStyle = .caption1
        case .caption2: uiStyle = .caption2
        default: uiStyle = .body
        }
        return UIFont.preferredFont(forTextStyle: uiStyle).pointSize
    }
}

extension Font {
    /// A text style in Bear Sans; `bold` for the emphasis styles (headlines and titles).
    static func tv(_ style: Font.TextStyle, bold: Bool = false) -> Font {
        TVFont.font(style, bold: bold)
    }
}
