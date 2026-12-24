import KodaCore
import SwiftUI

/// How summaries are written, and what this Apple TV keeps.
struct TVSettingsView: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section("Profile") {
                    NavigationLink { TVProfilesView() } label: {
                        HStack(spacing: 24) {
                            TVProfileAvatar(profile: model.activeProfile, size: 64)
                            Text(model.activeProfile.displayName)
                            Spacer()
                            if model.roster.profiles.count > 1 { Text("\(model.roster.profiles.count) profiles").foregroundStyle(.secondary) }
                        }
                    }
                }
                Section {
                    if model.savedProviders.isEmpty {
                        Text("Summaries are written by your own AI provider. Pair with your iPhone below to bring its API key here. Apple Intelligence isn't available on Apple TV.")
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("Provider", selection: Binding(get: { model.activeProvider }, set: { model.providerChoice = $0 })) {
                            ForEach(model.savedProviders) { Text($0.title).tag(Optional($0)) }
                        }
                        if let provider = model.activeProvider {
                            NavigationLink {
                                TVModelPicker(provider: provider)
                            } label: {
                                LabeledContent("Model", value: model.chosenModels[provider] ?? "Choose")
                            }
                        }
                        Picker("Detail", selection: $model.detail) {
                            ForEach(DigestDetail.allCases) { Text($0.title).tag($0) }
                        }
                        Toggle("Leave Out Sponsors", isOn: $model.skipsSponsors)
                    }
                } header: {
                    Text("Summaries")
                } footer: {
                    if let provider = model.activeProvider {
                        Text("A video's transcript is sent to \(provider.host ?? provider.title) when you summarize it, and only then.").foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle("Autoplay", isOn: $model.autoplaysVideos)
                    Toggle("Skip Sponsors", isOn: $model.jumpsOverSponsors)
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Autoplay plays the video YouTube suggests when one ends, after a few seconds to say no. Skip Sponsors jumps over sponsors, self-promotion and subscribe reminders as a video plays, where SponsorBlock's volunteers marked them. Each part is skipped once, so going back to it plays it. SponsorBlock is sent only the first four characters of a scrambled video ID.").foregroundStyle(.secondary)
                }
                Section("Look") {
                    NavigationLink { TVLookView() } label: {
                        LabeledContent("Theme and Accent", value: "\(model.pageTheme.title), \(model.accent.title)")
                    }
                }
                Section("Suggestions") {
                    let hidden = model.library.notInterested
                    NavigationLink { TVHiddenView() } label: {
                        LabeledContent("Not Interested", value: "\(hidden.channels.count + hidden.videos.count)")
                    }
                }
                Section {
                    Toggle("History: Subscribed Only", isOn: $model.recordsOnlySubscribed)
                } header: {
                    Text("Watch History")
                } footer: {
                    Text("With a YouTube account signed in, videos from channels you don't subscribe to stay out of your history. Keep Out of History, in the player and on a video's page, decides for one video.").foregroundStyle(.secondary)
                }
                Section {
                    NavigationLink("Pair with iPhone") { TVPairView() }
                } header: {
                    Text("Your Library")
                } footer: {
                    Text("Copies the profiles you choose, with their libraries, summaries and AI keys, from your iPhone over your Wi-Fi. A profile's YouTube sign-in comes only if you turn it on there.").foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Sync with iCloud", isOn: $model.syncsWithICloud)
                    if model.syncsWithICloud { Text(model.syncStatus).foregroundStyle(.secondary) }
                } header: {
                    Text("iCloud")
                } footer: {
                    Text("Keeps this profile level with your iPhone, iPad and Mac, with no pairing: history, watched videos and where you left them, saved moments, and the summaries. Removing something on one removes it on the others. Turn on Sync with iCloud for the profile on the iPhone too. Updates arrive when the app is open, and every few minutes.").foregroundStyle(.secondary)
                }
                Section("This Apple TV") {
                    Text("History, summaries and saved moments are kept on this Apple TV, and tvOS may clear them when space runs low. Pairing again brings them back from your iPhone. YouTube sign-ins are kept in the Keychain.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
        .onAppear { model.refreshProviders() }
    }
}

/// The models the provider's key can use, one to choose.
private struct TVModelPicker: View {
    let provider: AIProvider
    @Environment(TVModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let names = model.models[provider] {
                ForEach(names, id: \.self) { name in
                    Button {
                        model.chooseModel(name, for: provider)
                        dismiss()
                    } label: {
                        HStack {
                            Text(name)
                            Spacer()
                            if model.chosenModels[provider] == name { Image(systemName: "checkmark") }
                        }
                    }
                }
            } else if let failure = model.modelFailure {
                Text(failure).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("\(provider.title) Models")
        .task { await model.loadModels(for: provider) }
    }
}
