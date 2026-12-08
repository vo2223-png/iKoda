import CoreText
import Foundation
import SwiftUI

/// The listener's typefaces for Koda's text, headings and code. Nothing chosen keeps the system's
/// own, exactly as before. `Font.scaled` and `Font.scaledSystem`, which every piece of Koda's text
/// is set with, read this, so a choice reaches the whole interface and redraws it at once.
@MainActor
@Observable
final class Typography {
    static let shared = Typography()

    enum Role: String, CaseIterable, Identifiable {
        case text, heading, code

        var id: String { rawValue }

        var title: String {
            switch self {
            case .text: "Text Font"
            case .heading: "Headings Font"
            case .code: "Code Font"
            }
        }

        var key: String { "koda.font." + rawValue }
    }

    var text: AppFont? { didSet { save(text, for: .text) } }
    var heading: AppFont? { didSet { save(heading, for: .heading) } }
    var code: AppFont? { didSet { save(code, for: .code) } }

    /// Every choice that's in this build, in the order the pickers list them. Found the first time
    /// a picker asks, so a listener who never opens Typography never pays for it.
    var available: [AppFont] {
        if let found = foundAvailable { return found }
        registerBundledFonts()
        let found = AppFont.allCases.filter(\.isAvailable)
        foundAvailable = found
        return found
    }

    @ObservationIgnored private var foundAvailable: [AppFont]?
    @ObservationIgnored private var hasRegistered = false

    private init() {
        let defaults = UserDefaults.standard
        // The files are registered only when a font of the listener's is to be used (or listed), so
        // the system's own typefaces, the default, cost nothing at launch.
        func stored(_ role: Role) -> AppFont? {
            guard let font = defaults.string(forKey: role.key).flatMap(AppFont.init(rawValue:)) else { return nil }
            registerBundledFonts()
            return font.isAvailable ? font : nil
        }
        text = stored(.text)
        heading = stored(.heading)
        code = stored(.code)
    }

    subscript(role: Role) -> AppFont? {
        get {
            switch role {
            case .text: text
            case .heading: heading
            case .code: code
            }
        }
        set {
            switch role {
            case .text: text = newValue
            case .heading: heading = newValue
            case .code: code = newValue
            }
        }
    }

    var isCustom: Bool { text != nil || heading != nil || code != nil }

    func restoreDefaults() {
        text = nil
        heading = nil
        code = nil
    }

    /// The font for a text style: headings for the large styles, the text font for the rest.
    func font(for style: Font.TextStyle, macSize: CGFloat) -> Font? {
        let isHeading: Bool
        switch style {
        case .largeTitle, .title, .title2, .title3, .headline: isHeading = true
        default: isHeading = false
        }
        guard let choice = isHeading ? (heading ?? text) : text else { return nil }
        #if os(macOS)
        return choice.font(size: macSize * InterfaceScale.shared.factor, weight: style == .headline ? .bold : .regular)
        #else
        return choice.font(size: Self.phoneSize(of: style), weight: style == .headline ? .semibold : .regular, relativeTo: style)
        #endif
    }

    /// The font for a fixed size: the code font for monospaced text, headings for large type.
    func font(size: CGFloat, weight: Font.Weight, design: Font.Design) -> Font? {
        let choice: AppFont?
        if design == .monospaced {
            choice = code
        } else if size >= 22 {
            choice = heading ?? text
        } else {
            choice = text
        }
        guard let choice else { return nil }
        #if os(macOS)
        return choice.font(size: size * InterfaceScale.shared.factor, weight: weight)
        #else
        return choice.font(size: size, weight: weight)
        #endif
    }

    /// The iPhone's text style sizes at the default Dynamic Type setting; a chosen font scales
    /// from these as the system's own does.
    private static func phoneSize(of style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
    }

    private func save(_ font: AppFont?, for role: Role) {
        UserDefaults.standard.set(font?.rawValue, forKey: role.key)
    }

    /// Makes every font file in the app's resources usable by name, for this run.
    private func registerBundledFonts() {
        guard !hasRegistered else { return }
        hasRegistered = true
        let urls = ["otf", "ttf"].flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
        guard !urls.isEmpty else { return }
        CTFontManagerRegisterFontsForURLs(urls as CFArray, .process, nil)
    }
}
