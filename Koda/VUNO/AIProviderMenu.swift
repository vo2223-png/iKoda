import KodaCore
import SwiftUI

/// The way to change who reads for Ask This Video and Comment Insights: a menu of providers and,
/// for a cloud one, its models. A glass pill that says where the text goes, or just the icon.
struct AIProviderMenu: View {
    enum Style {
        case pill(sends: String)
        case icon
    }

    let style: Style
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        let provider = settings.aiProvider
        Menu {
            Section("On This Device") {
                providerButton(.apple)
            }
            Section("Cloud") {
                ForEach(AIProvider.allCases.filter(\.isCloud)) { providerButton($0) }
            }
            if provider.isCloud, app.ai.hasKey(provider) {
                let models = app.ai.models[provider] ?? []
                let chosen = settings.aiModel(for: provider)
                Section("\(provider.title) Model") {
                    Picker("Model", selection: Binding(get: { chosen }, set: { settings.setAIModel($0, for: provider) })) {
                        if !chosen.isEmpty, !models.contains(chosen) { Text(chosen).tag(chosen) }
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    if models.isEmpty {
                        Text(app.ai.loading.contains(provider) ? "Loading Models…" : "No Models Found")
                    }
                    Button("Reload Models", systemImage: "arrow.clockwise") {
                        Task { await app.ai.loadModels(provider, refresh: true) }
                    }
                }
            }
        } label: {
            switch style {
            case .pill(let sends):
                pillLabel(provider, sends: sends)
            case .icon:
                Image(systemName: provider.symbol)
                    .font(.scaledSystem(size: 15, weight: .semibold))
                    .symbolRenderingMode(provider.isCloud ? .hierarchical : .multicolor)
                    .frame(width: 36, height: 36)
                    .contentShape(.circle)
            }
        }
        .menuStyle(.button)
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .glassEffect(.regular.interactive(), in: .capsule)
        .task(id: provider) { await app.ai.loadModels(provider) }
        .accessibilityLabel("Reads with \(title(provider))")
        .accessibilityHint("Choose the provider and model")
    }

    private func pillLabel(_ provider: AIProvider, sends: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: provider.symbol)
                .font(.scaledSystem(size: 15, weight: .semibold))
                .symbolRenderingMode(provider.isCloud ? .hierarchical : .multicolor)
                .frame(width: 30, height: 30)
                .background(.quaternary, in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(title(provider))
                    .font(.scaled(.footnote).weight(.semibold))
                    .foregroundStyle(.primary)
                Text(provider.isCloud ? "\(sends) is sent to \(provider.title)" : "Stays on this device")
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.scaledSystem(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.leading, 5)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
        .contentShape(.capsule)
    }

    private func providerButton(_ choice: AIProvider) -> some View {
        let usable = !choice.isCloud || app.ai.hasKey(choice)
        return Button {
            app.settings.aiProvider = choice
        } label: {
            if app.settings.aiProvider == choice {
                Label(choice.title, systemImage: "checkmark")
            } else {
                Text(usable ? choice.title : "\(choice.title) (Add Key in Settings)")
            }
        }
        .disabled(!usable)
    }

    /// The provider, and for a cloud one the model it will use.
    private func title(_ provider: AIProvider) -> String {
        guard provider.isCloud else { return provider.title }
        let model = app.settings.aiModel(for: provider)
        return model.isEmpty ? "\(provider.title) · Choose a Model" : "\(provider.title) · \(model)"
    }
}
