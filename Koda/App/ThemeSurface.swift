import SwiftUI

extension View {
    /// Light for a tinted theme, and its page colour behind every page: lists and navigation
    /// containers stop painting their own so the colour shows through. The plain themes leave
    /// the system's colours alone.
    @ViewBuilder
    func themed(_ settings: AppSettings) -> some View {
        if let surface = settings.theme.surface {
            preferredColorScheme(settings.theme.colorScheme)
                .background(surface.ignoresSafeArea())
                .tint(settings.accent.color)
        } else {
            preferredColorScheme(settings.theme.colorScheme)
                .tint(settings.accent.color)
        }
    }
}

/// A page of a stack takes the tinted theme's colour: a page paints its own background, so the
/// colour has to be set where each page is made (`routeDestinations`).
struct PageSurface: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        if let surface = app.settings.theme.surface {
            content
                .scrollContentBackground(.hidden)
                .presentationBackground(surface)
                #if os(iOS)
                .containerBackground(surface, for: .navigation)
                #else
                .background(surface)
                #endif
        } else {
            content
        }
    }
}
