import CoreText
import SwiftUI

/// The typefaces the listener can choose for Koda's text, headings and code: the lists of
/// Nyukka and WorkOS. The files live in `Koda/Fonts` and stay out of git (several are licensed for
/// personal use and the repository is public), so a choice whose file isn't in the build is left
/// out of the pickers (`isAvailable`).
enum AppFont: String, CaseIterable, Identifiable {
    // Bear
    case bearSans = "BearSansUI-Regular"
    case bearSansItalic = "BearSansUI-Italic"
    case bearSansMedium = "BearSansUI-Medium"
    case bearSansMediumItalic = "BearSansUI-MediumItalic"
    case bearSansBold = "BearSansUI-Bold"
    case bearSansBoldItalic = "BearSansUI-BoldItalic"
    case bearHeading = "BearSansUIHeading-Regular"
    case bearHeadingItalic = "BearSansUIHeading-SemBdIta"
    case bearHeadingBold = "BearSansUIHeading-Bold"
    case bearHeadingBoldItalic = "BearSansUIHeading-BoldItalic"
    // Reading and code
    case openDyslexic = "OpenDyslexic-Regular"
    case openDyslexicBold = "OpenDyslexic-Bold"
    case openDyslexicItalic = "OpenDyslexic-Italic"
    case openDyslexicBoldItalic = "OpenDyslexic-BoldItalic"
    case openDyslexicMono = "OpenDyslexicMono-Regular"
    case robotoMono = "RobotoMono-Regular"
    case jetBrainsMono = "JetBrainsMono-Regular"
    case monopack = "Monopack-Regular"
    // WorkOS
    case circular = "CircularStd-Bold"
    case beckman = "BeckmanFree"
    case lazyWorker = "LazyWorker"
    case qargeo = "Qargeo-Regular"
    case gilroy = "Gilroy-Light"
    case jakarta = "PlusJakartaSans-Regular"
    case inter = "Inter-Regular"
    case bricolage = "BricolageGrotesque-96ptExtraBold_Regular"
    case instrumentSerif = "InstrumentSerif-Regular"
    case instrumentSans = "InstrumentSans-Regular"
    // The system's
    case avenir = "AvenirNext-Regular"
    case helvetica = "HelveticaNeue"
    case georgia = "Georgia"
    case menlo = "Menlo-Regular"
    case courier = "Courier"
    case systemSerif = "System Serif"
    case rounded = "System Rounded"
    case systemMono = "System Mono"
    case system = "System"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bearSans: "Bear Sans Regular"
        case .bearSansItalic: "Bear Sans Italic"
        case .bearSansMedium: "Bear Sans Medium"
        case .bearSansMediumItalic: "Bear Sans Medium Italic"
        case .bearSansBold: "Bear Sans Bold"
        case .bearSansBoldItalic: "Bear Sans Bold Italic"
        case .bearHeading: "Bear Heading Regular"
        case .bearHeadingItalic: "Bear Heading Italic"
        case .bearHeadingBold: "Bear Heading Bold"
        case .bearHeadingBoldItalic: "Bear Heading Bold Italic"
        case .openDyslexic: "OpenDyslexic"
        case .openDyslexicBold: "OpenDyslexic Bold"
        case .openDyslexicItalic: "OpenDyslexic Italic"
        case .openDyslexicBoldItalic: "OpenDyslexic Bold Italic"
        case .openDyslexicMono: "OpenDyslexic Mono"
        case .robotoMono: "Roboto Mono"
        case .jetBrainsMono: "JetBrains Mono"
        case .monopack: "Monopack"
        case .circular: "Circular Std"
        case .beckman: "Beckman Sans"
        case .lazyWorker: "Lazy Worker"
        case .qargeo: "Qargeo"
        case .gilroy: "Gilroy Light"
        case .jakarta: "Plus Jakarta Sans"
        case .inter: "Inter"
        case .bricolage: "Bricolage Grotesque"
        case .instrumentSerif: "Instrument Serif"
        case .instrumentSans: "Instrument Sans"
        case .avenir: "Avenir Next"
        case .helvetica: "Helvetica Neue"
        case .georgia: "Georgia"
        case .menlo: "Menlo"
        case .courier: "Courier"
        case .systemSerif: "System Serif (New York)"
        case .rounded: "Rounded"
        case .systemMono: "Monospaced"
        case .system: "System Sans"
        }
    }

    /// Faces by CSS weight for a family that has them, so bold text picks the real bold face; a
    /// choice without an entry is exactly one face.
    private var weights: [Int: String]? {
        switch self {
        case .bearSans: [400: "BearSansUI-Regular", 500: "BearSansUI-Medium", 700: "BearSansUI-Bold"]
        case .bearHeading: [400: "BearSansUIHeading-Regular", 700: "BearSansUIHeading-Bold"]
        case .openDyslexic: [400: "OpenDyslexic-Regular", 700: "OpenDyslexic-Bold"]
        case .qargeo: [100: "Qargeo-Thin", 400: "Qargeo-Regular", 500: "Qargeo-Medium", 700: "Qargeo-Bold"]
        case .jakarta: [300: "PlusJakartaSans-Regular_Light", 400: "PlusJakartaSans-Regular", 500: "PlusJakartaSans-Regular_Medium",
                        600: "PlusJakartaSans-Regular_SemiBold", 700: "PlusJakartaSans-Regular_Bold"]
        case .inter: [300: "Inter-Regular_Light", 400: "Inter-Regular", 500: "Inter-Regular_Medium",
                      600: "Inter-Regular_SemiBold", 700: "Inter-Regular_Bold"]
        case .bricolage: [300: "BricolageGrotesque-96ptExtraBold_Light", 400: "BricolageGrotesque-96ptExtraBold_Regular",
                          500: "BricolageGrotesque-96ptExtraBold_Medium", 600: "BricolageGrotesque-96ptExtraBold_SemiBold",
                          700: "BricolageGrotesque-96ptExtraBold_Bold"]
        case .instrumentSans: [400: "InstrumentSans-Regular", 500: "InstrumentSans-Regular_Medium",
                               600: "InstrumentSans-Regular_SemiBold", 700: "InstrumentSans-Regular_Bold"]
        case .jetBrainsMono: [300: "JetBrainsMonoRoman-Light", 400: "JetBrainsMono-Regular", 500: "JetBrainsMonoRoman-Medium",
                              700: "JetBrainsMonoRoman-Bold"]
        case .avenir: [400: "AvenirNext-Regular", 500: "AvenirNext-Medium", 600: "AvenirNext-DemiBold", 700: "AvenirNext-Bold"]
        case .helvetica: [400: "HelveticaNeue", 500: "HelveticaNeue-Medium", 700: "HelveticaNeue-Bold"]
        case .georgia: [400: "Georgia", 700: "Georgia-Bold"]
        case .menlo: [400: "Menlo-Regular", 700: "Menlo-Bold"]
        case .courier: [400: "Courier", 700: "Courier-Bold"]
        default: nil
        }
    }

    /// The system's own designs, drawn with `Font.system`.
    private var systemDesign: Font.Design? {
        switch self {
        case .system: .default
        case .systemSerif: .serif
        case .rounded: .rounded
        case .systemMono: .monospaced
        default: nil
        }
    }

    /// Whether this build holds the typeface (a file in `Koda/Fonts`, or one the system has).
    var isAvailable: Bool {
        if systemDesign != nil { return true }
        let name = weights?[400] ?? rawValue
        return CTFontCreateWithName(name as CFString, 12, nil).fontName(matches: name)
    }

    /// The font at a size and weight; a family follows the weight to the nearest face it has.
    func font(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle? = nil) -> Font {
        if let design = systemDesign { return .system(size: size, weight: weight, design: design) }
        let face: String
        if let weights {
            let wanted = weight.css
            face = weights.min { abs($0.key - wanted) < abs($1.key - wanted) }?.value ?? rawValue
        } else {
            face = rawValue
        }
        if let style { return .custom(face, size: size, relativeTo: style) }
        return .custom(face, fixedSize: size)
    }

    /// The choice drawn in itself, for the pickers.
    var preview: Font { font(size: 17, weight: .regular) }
}

private extension CTFont {
    /// CoreText answers any name with a substitute; this is whether it found the one asked for.
    func fontName(matches name: String) -> Bool {
        CTFontCopyPostScriptName(self) as String == name
    }
}

extension Font.Weight {
    /// The CSS weight number a weight stands for, to pick among a family's faces.
    var css: Int {
        switch self {
        case .ultraLight: 100
        case .thin: 200
        case .light: 300
        case .regular: 400
        case .medium: 500
        case .semibold: 600
        case .bold: 700
        case .heavy: 800
        case .black: 900
        default: 400
        }
    }
}
