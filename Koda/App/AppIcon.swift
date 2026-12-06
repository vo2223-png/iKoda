import OSLog
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

private let log = Logger(subsystem: "Koda", category: "AppIcon")

/// The icons the listener can pick from (Settings → Look and Feel on the iPhone, Appearance on
/// the Mac). The iPhone changes its Home Screen icon, as Apple's own apps let it. macOS has no
/// alternate app icons, so the Mac changes the Dock's picture while Koda runs, as apps there do;
/// Finder keeps the app's own.
enum AppIcon: String, CaseIterable, Identifiable {
    case standard, aurora

    var id: Self { self }

    var title: String {
        switch self {
        case .standard: "Koda"
        case .aurora: "Aurora"
        }
    }

    /// The asset catalog's alternate icon (`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`);
    /// nil is the app's own.
    var alternateName: String? {
        switch self {
        case .standard: nil
        case .aurora: "AppIconAurora"
        }
    }

    /// The icon drawn as macOS shows one (a rounded square inside a margin, with its shadow), for
    /// the pickers and the Mac's Dock.
    var preview: String {
        switch self {
        case .standard: "KodaIcon"
        case .aurora: "AuroraIcon"
        }
    }

    /// Puts the icon where the system shows it. Called when the choice changes and, on the Mac,
    /// at every launch (the Dock forgets it when Koda quits).
    func apply() {
        #if os(iOS)
        let application = UIApplication.shared
        guard application.supportsAlternateIcons, application.alternateIconName != alternateName else { return }
        let name = alternateName
        Task {
            do {
                try await application.setAlternateIconName(name)
            } catch {
                log.error("Couldn't change the app icon: \(error.localizedDescription)")
            }
        }
        #elseif os(macOS)
        // nil gives the Dock back the app's own icon.
        NSApplication.shared.applicationIconImage = self == .standard ? nil : NSImage(named: preview)
        #endif
    }
}

/// An icon's picture, cut as the platform shows icons: the preview's macOS margin and shadow
/// are scaled away and the art clipped to the iPhone's rounded square, or kept on the Mac.
struct AppIconImage: View {
    let icon: AppIcon
    let side: CGFloat

    var body: some View {
        if Platform.isMac {
            Image(icon.preview)
                .resizable()
                .frame(width: side, height: side)
        } else {
            // The art fills 824 of the preview's 1024 points.
            Image(icon.preview)
                .resizable()
                .frame(width: side * 1024 / 824, height: side * 1024 / 824)
                .frame(width: side, height: side)
                .clipShape(.rect(cornerRadius: side * 0.225, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                        .strokeBorder(.separator, lineWidth: 0.5)
                }
        }
    }
}

/// The iPhone's App Icon page: the icons in a list, the chosen one ticked, as Settings lists
/// choices.
struct AppIconSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                ForEach(AppIcon.allCases) { icon in
                    Button {
                        settings.appIcon = icon
                    } label: {
                        HStack(spacing: 16) {
                            AppIconImage(icon: icon, side: 60)
                                .accessibilityHidden(true)
                            Text(icon.title)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if settings.appIcon == icon {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.tint)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(.rect)
                    }
                    .accessibilityAddTraits(settings.appIcon == icon ? .isSelected : [])
                }
            } footer: {
                Text("The icon on your Home Screen. iOS tells you when it changes.")
            }
        }
        .navigationTitle("App Icon")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sensoryFeedback(.selection, trigger: settings.appIcon)
    }
}

/// The Mac's choice: the icons side by side, the chosen one ringed, as System Settings shows
/// Appearance.
struct MacAppIconPicker: View {
    @Binding var selection: AppIcon

    var body: some View {
        HStack(spacing: 14) {
            ForEach(AppIcon.allCases) { icon in
                Button {
                    selection = icon
                } label: {
                    VStack(spacing: 5) {
                        AppIconImage(icon: icon, side: CGFloat(56).scaled)
                            .padding(3)
                            .overlay {
                                RoundedRectangle(cornerRadius: CGFloat(16).scaled, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: 3)
                                    .opacity(selection == icon ? 1 : 0)
                            }
                        Text(icon.title)
                            .font(.scaledSystem(size: 11))
                            .foregroundStyle(selection == icon ? .primary : .secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(icon.title)
                .accessibilityAddTraits(selection == icon ? .isSelected : [])
            }
        }
    }
}
