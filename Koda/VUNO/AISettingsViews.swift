import KodaCore
import SwiftUI

/// The listener's model for one cloud provider, chosen from what the provider says its key can use.
private struct AIModelPicker: View {
    let provider: AIProvider
    @Environment(AppModel.self) private var app

    var body: some View {
        let models = app.ai.models[provider] ?? []
        let chosen = app.settings.aiModel(for: provider)
        HStack(spacing: 8) {
            if app.ai.loading.contains(provider) {
                ProgressView().controlSize(.small)
            }
            Picker("Model", selection: Binding(get: { chosen }, set: { app.settings.setAIModel($0, for: provider) })) {
                if chosen.isEmpty { Text("Choose…").tag("") }
                // A model picked earlier stays shown while the list loads or if it was withdrawn.
                if !chosen.isEmpty, !models.contains(chosen) { Text(chosen).tag(chosen) }
                ForEach(models, id: \.self) { Text($0).tag($0) }
            }
            Button("Reload Models", systemImage: "arrow.clockwise") {
                Task { await app.ai.loadModels(provider, refresh: true) }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(app.ai.loading.contains(provider))
        }
        .task(id: provider) { await app.ai.loadModels(provider) }
    }
}

/// The key field of one provider: a secure field to paste into, or "Saved" with Remove.
private struct AIKeyControl: View {
    let provider: AIProvider
    @Environment(AppModel.self) private var app
    @State private var draft = ""
    @State private var failed = false

    var body: some View {
        if app.ai.hasKey(provider) {
            HStack {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                Button("Remove", role: .destructive) { app.ai.remove(provider) }
                    .buttonStyle(.borderless)
            }
        } else {
            HStack {
                SecureField("API Key", text: $draft)
                    .onSubmit(save)
                Button("Save", action: save)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert("Couldn't Save the Key", isPresented: $failed) {
                Button("OK") {}
            } message: {
                Text("The Keychain wouldn't keep it. Try again.")
            }
        }
    }

    private func save() {
        guard app.ai.save(draft, for: provider) else {
            failed = !draft.isEmpty
            return
        }
        draft = ""
        Task { await app.ai.loadModels(provider) }
    }
}

private extension AIProvider {
    var privacyNote: String {
        guard let host else { return "Everything stays on this device." }
        return "The key is kept in the Keychain and synced through iCloud Keychain. It, and a video's transcript when you ask about it, are sent only to \(host)."
    }
}

/// iPhone: Settings → Ask This Video.
struct AISettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                Picker("Provider", selection: $settings.aiProvider) {
                    ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Reads a video's transcript to answer questions and summarize it. Apple Intelligence works on this device; the others send the transcript to that company.")
            }
            Section {
                Toggle("Key Moments in Summaries", isOn: $settings.showsKeyMoments)
            } footer: {
                Text("Lists the moments of the video a summary draws on, each playing the video from there.")
            }
            ForEach(AIProvider.allCases.filter(\.isCloud)) { provider in
                Section {
                    AIKeyControl(provider: provider)
                    if app.ai.hasKey(provider) {
                        AIModelPicker(provider: provider)
                        if let failure = app.ai.modelFailure[provider] {
                            Text(failure).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(provider.title)
                } footer: {
                    Text(provider.privacyNote)
                }
            }
        }
        .navigationTitle("Ask This Video")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Mac: the Ask This Video pane.
struct MacAIPane: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        VStack(alignment: .leading, spacing: 20) {
        MacSettingsGroup(title: "Ask This Video",
                         footer: "Reads a video's transcript to answer questions and summarize it. Apple Intelligence works on this Mac; the others send the transcript to that company.") {
            MacSettingsRow(title: "Provider") {
                Picker("Provider", selection: $settings.aiProvider) {
                    ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }
        }
        MacSettingsGroup(footer: "Lists the moments of the video a summary draws on, each playing the video from there.") {
            MacSettingsToggle(title: "Key Moments in Summaries", isOn: $settings.showsKeyMoments)
        }
        ForEach(AIProvider.allCases.filter(\.isCloud)) { provider in
            MacSettingsGroup(title: provider.title, footer: app.ai.modelFailure[provider] ?? provider.privacyNote) {
                MacSettingsRow(title: "API Key") { AIKeyControl(provider: provider) }
                if app.ai.hasKey(provider) {
                    MacSettingsRow(title: "Model") { AIModelPicker(provider: provider) }
                }
            }
        }
        }
    }
}

extension AIProvider {
    /// What stands for the provider beside its name.
    var symbol: String {
        switch self {
        case .apple: "apple.intelligence"
        case .openAI: "sparkle"
        case .gemini: "sparkles"
        case .groq: "bolt.fill"
        case .nvidia: "cpu"
        }
    }
}
