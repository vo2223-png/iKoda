import SwiftUI

/// A grid of colour swatches for the accent colour, wrapping to the width it has. The chosen one
/// is ringed and carries a check mark, so it never relies on colour alone.
struct AccentPicker: View {
    @Binding var selection: AppSettings.Accent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 44), spacing: 0)], alignment: .leading, spacing: 4) {
            ForEach(AppSettings.Accent.allCases) { accent in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = accent }
                } label: {
                    Circle()
                        .fill(accent.color ?? Color("AccentColor"))
                        .frame(width: 28, height: 28)
                        .overlay {
                            if selection == accent {
                                Image(systemName: "checkmark")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(colorScheme == .dark && accent.isPaleInDark ? .black : .white)
                            }
                        }
                        .padding(3)
                        .overlay {
                            Circle().strokeBorder(.primary.opacity(selection == accent ? 0.9 : 0), lineWidth: 2)
                        }
                        .frame(width: 40, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accent.title)
                .accessibilityAddTraits(selection == accent ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}
