import SwiftUI

/// Settings → Typography (iPhone): a typeface for text, headings and code, a live preview, and a
/// way back to the system's own. As Nyukka's Typography page.
struct TypographySettingsView: View {
    private let typography = Typography.shared

    var body: some View {
        Form {
            Section {
                ForEach(Typography.Role.allCases) { role in
                    NavigationLink {
                        FontPickerView(role: role)
                    } label: {
                        LabeledContent(role.title, value: typography[role]?.title ?? "System Default")
                    }
                }
            } footer: {
                Text("System Default keeps the faces iOS draws Koda in. Text Font sets the interface's text, Headings Font its titles, and Code Font text set in a monospaced face, such as times and counts.")
            }

            Section("Preview") {
                TypographyPreview()
            }

            if typography.isCustom {
                Section {
                    Button("Restore Defaults", role: .destructive) { typography.restoreDefaults() }
                }
            }
        }
        .navigationTitle("Typography")
        .navigationBarTitleDisplayModeInline()
    }
}

/// Every typeface in the build, each drawn in itself, with the system's own first.
private struct FontPickerView: View {
    let role: Typography.Role
    private let typography = Typography.shared

    var body: some View {
        List {
            row("System Default", font: nil, preview: .body)
            ForEach(typography.available) { font in
                row(font.title, font: font, preview: font.preview)
            }
        }
        .navigationTitle(role.title)
        .navigationBarTitleDisplayModeInline()
    }

    private func row(_ title: String, font: AppFont?, preview: Font) -> some View {
        Button {
            typography[role] = font
        } label: {
            HStack {
                Text(title).font(preview)
                Spacer()
                if typography[role] == font {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(typography[role] == font ? .isSelected : [])
    }
}

/// A heading, a paragraph and a line of code in the chosen faces.
struct TypographyPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Make time for good ideas").font(.scaled(.title3))
            Text("Keep your music readable. A paragraph wraps naturally, so you can judge the text font at reading length.")
                .font(.scaled(.body))
            Text("3:42 · 128 kbps · 1,204 plays").font(.scaledSystem(size: 13, design: .monospaced))
        }
        .padding(.vertical, 4)
    }
}

private extension View {
    /// The inline title mode, which the Mac has no use for.
    func navigationBarTitleDisplayModeInline() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
