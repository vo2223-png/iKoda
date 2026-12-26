import KodaCore
import SwiftUI

/// Every setting as a tile, so they fit one screen. The line at the foot explains the focused one.
struct TVSettingsView: View {
    @Environment(TVModel.self) private var model
    @FocusState private var focus: Item?

    private enum Item: Hashable {
        case provider(AIProvider), modelName, detail
        case autoplay, skipSponsors, leaveOut, subscribedOnly, hidden, theme, pair, sync, profiles, storage
    }

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 32), count: 5)

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 32) {
                Text("Settings").font(.tv(.title3)).fontWeight(.bold).accessibilityAddTraits(.isHeader)
                summaries
                LazyVGrid(columns: Self.columns, spacing: 32) { tiles }
                    .focusSection()
                Text(explanation)
                    .font(.tv(.caption)).foregroundStyle(.secondary)
                    .lineLimit(3, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 80)
        }
        .onAppear { model.refreshProviders() }
    }

    /// The providers with a key here, then what a summary is written with.
    private var summaries: some View {
        HStack(spacing: 32) {
            if model.savedProviders.isEmpty {
                NavigationLink { TVPairView() } label: {
                    TVSettingTile(symbol: "sparkles", title: "No AI provider", value: "Pair with iPhone")
                }
                .buttonStyle(TVTileStyle())
            } else {
                ForEach(model.savedProviders) { provider in
                    let chosen = model.activeProvider == provider
                    Button { model.providerChoice = provider } label: {
                        TVSettingTile(symbol: Self.symbol(provider), title: provider.title, value: "Cloud", centered: true)
                    }
                    .buttonStyle(TVTileStyle(selected: chosen))
                    .focused($focus, equals: .provider(provider))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
                if let provider = model.activeProvider {
                    NavigationLink { TVModelPicker(provider: provider) } label: {
                        TVSettingTile(symbol: "slider.horizontal.3", title: "Model", value: model.chosenModels[provider] ?? "Choose")
                    }
                    .buttonStyle(TVTileStyle())
                    .focused($focus, equals: .modelName)
                }
                Button {
                    let all = DigestDetail.allCases
                    let next = (all.firstIndex(of: model.detail) ?? 0) + 1
                    model.detail = all[all.index(all.startIndex, offsetBy: next % all.count)]
                } label: {
                    TVSettingTile(symbol: "text.alignleft", title: "Detail", value: model.detail.title)
                }
                .buttonStyle(TVTileStyle())
                .focused($focus, equals: .detail)
            }
        }
        .focusSection()
    }

    @ViewBuilder private var tiles: some View {
        @Bindable var model = model
        toggle(.autoplay, "play.square.stack", "Autoplay", $model.autoplaysVideos)
        toggle(.skipSponsors, "forward.end", "Skip Sponsors", $model.jumpsOverSponsors)
        toggle(.leaveOut, "line.3.horizontal.decrease", "Leave Out Sponsors", $model.skipsSponsors)
        toggle(.subscribedOnly, "eye.slash", "Subscribed Only", $model.recordsOnlySubscribed)
        link(.hidden, "hand.thumbsdown", "Not Interested",
             "\(self.model.library.notInterested.channels.count + self.model.library.notInterested.videos.count) hidden") { TVHiddenView() }
        link(.theme, "paintpalette", "Look", "\(self.model.pageTheme.title), \(self.model.accent.title)") { TVLookView() }
        link(.pair, "iphone", "Pair with iPhone", "Copy library") { TVPairView() }
        toggle(.sync, "icloud", "iCloud Sync", $model.syncsWithICloud)
        link(.profiles, "person.crop.circle", "Profile", self.model.activeProfile.displayName) { TVProfilesView() }
        // Nothing to change: focusing it says what this Apple TV keeps.
        Button {} label: { TVSettingTile(symbol: "info.circle", title: "This Apple TV", value: "Storage") }
            .buttonStyle(TVTileStyle())
            .focused($focus, equals: .storage)
    }

    private func toggle(_ item: Item, _ symbol: String, _ title: String, _ value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            TVSettingTile(symbol: symbol, title: title, value: value.wrappedValue ? "On" : "Off")
        }
        .buttonStyle(TVTileStyle(selected: value.wrappedValue))
        .focused($focus, equals: item)
        .accessibilityAddTraits(.isToggle)
    }

    private func link(_ item: Item, _ symbol: String, _ title: String, _ value: String,
                      @ViewBuilder to destination: @escaping () -> some View) -> some View {
        NavigationLink(destination: destination) { TVSettingTile(symbol: symbol, title: title, value: value) }
            .buttonStyle(TVTileStyle())
            .focused($focus, equals: item)
    }

    private var explanation: String {
        let sends = model.activeProvider.map { "A video's transcript is sent to \($0.host ?? $0.title) when you summarize it, and only then." }
            ?? "Summaries are written by your own AI provider. Pair with your iPhone to bring its API key here."
        return switch focus {
        case .provider, .modelName, nil: sends
        case .detail: "How long a summary is. Press to change it. \(sends)"
        case .autoplay: "Plays the video YouTube suggests when one ends, after a few seconds to say no."
        case .skipSponsors: "Jumps over sponsors, self-promotion and subscribe reminders that SponsorBlock's volunteers marked. It is sent only the first four characters of a scrambled video ID."
        case .leaveOut: "Keeps sponsor segments out of summaries."
        case .subscribedOnly: "With a YouTube account signed in, videos from channels you don't subscribe to stay out of your watch history."
        case .hidden: "The videos and channels you hid from suggestions."
        case .theme: "Theme and accent colour."
        case .pair: "Copies the profiles you choose, with their libraries, summaries and AI keys, from your iPhone over Wi-Fi. A YouTube sign-in comes only if you turn it on there."
        case .sync: model.syncsWithICloud
            ? "\(model.syncStatus)"
            : "Keeps history, saved moments and summaries level with your iPhone, iPad and Mac. Removing something on one removes it on the others."
        case .profiles: "Who is watching. \(model.roster.profiles.count) on this Apple TV."
        case .storage: "History, summaries and saved moments are kept here, and tvOS may clear them when space runs low. Pairing again brings them back. YouTube sign-ins are kept in the Keychain."
        }
    }

    private static func symbol(_ provider: AIProvider) -> String {
        switch provider {
        case .apple: "apple.logo"
        case .openAI: "circle.hexagongrid.fill"
        case .gemini: "sparkle"
        case .groq: "bolt.fill"
        case .nvidia: "cpu.fill"
        }
    }
}

/// A setting's picture, name and value.
private struct TVSettingTile: View {
    let symbol: String
    let title: String
    let value: String
    var centered = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 8) {
            Image(systemName: symbol).font(.tv(.title3)).frame(height: 56).accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(title).font(.tv(.caption)).fontWeight(.semibold).lineLimit(1)
            Text(value).font(.tv(.caption2)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 210, maxHeight: 210, alignment: centered ? .center : .leading)
    }
}

/// Tinted and outlined in the accent colour when chosen or on; filled with it under focus.
private struct TVTileStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration, selected: selected) }

    private struct Tile: View {
        let configuration: Configuration
        let selected: Bool
        @Environment(\.isFocused) private var focused
        @Environment(TVModel.self) private var model

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            configuration.label
                .environment(\.colorScheme, focused ? .light : .dark)
                .background(focused ? model.accent.color : selected ? model.accent.color.opacity(0.18) : .white.opacity(0.08), in: shape)
                .overlay { shape.strokeBorder(model.accent.color, lineWidth: selected ? 3 : 0) }
                .scaleEffect(configuration.isPressed ? 0.98 : focused ? 1.06 : 1)
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 24, y: 14)
                .animation(.smooth(duration: 0.2), value: focused)
        }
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
