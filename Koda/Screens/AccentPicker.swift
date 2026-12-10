import SwiftUI

/// A row of colour swatches for the accent colour. The chosen one is ringed and carries a check
/// mark, so it never relies on colour alone.
struct AccentPicker: View {
    @Binding var selection: AppSettings.Accent

    var body: some View {
        HStack(spacing: 0) {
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
                                    .foregroundStyle(.white)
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
