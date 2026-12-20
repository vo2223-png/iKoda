import KodaCore
import SwiftUI

/// A profile's drawn picture: its colourway and first letter, or its account's picture when it has one.
struct TVProfileAvatar: View {
    let profile: KodaProfile
    var size: CGFloat = 84

    var body: some View {
        let colors = profile.avatar.colorway
        ZStack {
            Circle().fill(Color(red: colors.fill.red, green: colors.fill.green, blue: colors.fill.blue))
            if profile.picture == .account, let url = profile.accountPhoto {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { initial(colors) }
                    .clipShape(Circle())
            } else {
                initial(colors)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func initial(_ colors: KodaAvatar.Colorway) -> some View {
        Text(String(profile.displayName.prefix(1)).uppercased())
            .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
            .foregroundStyle(Color(red: colors.ink.red, green: colors.ink.green, blue: colors.ink.blue))
    }
}

/// The profiles on this Apple TV: choose whose library and account it shows. Hold Select on one to
/// let its YouTube account go from this Apple TV, or to take the profile off.
struct TVProfilesView: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        List {
            Section {
                ForEach(model.roster.profiles) { profile in
                    Button { model.switchProfile(to: profile.id) } label: {
                        HStack(spacing: 28) {
                            TVProfileAvatar(profile: profile)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(profile.displayName)
                                Text(detail(profile)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if profile.id == model.roster.activeID { Image(systemName: "checkmark") }
                        }
                    }
                    .contextMenu {
                        if profile.isSignedIn { Button("Remove YouTube Sign-In", role: .destructive) { model.signOut(profile.id) } }
                        if model.roster.profiles.count > 1 { Button("Remove Profile", role: .destructive) { model.remove(profile.id) } }
                    }
                }
            } footer: {
                Text("Profiles come from your iPhone: pair again to bring more. Hold Select on a profile to remove its YouTube sign-in or the profile itself. Removing a sign-in here doesn't sign the account out on your iPhone.")
            }
        }
        .navigationTitle("Profiles")
    }

    private func detail(_ profile: KodaProfile) -> String {
        guard profile.isSignedIn else { return "No YouTube account" }
        if profile.isExpired { return "YouTube sign-in ended. Sign in again on your iPhone, then pair again." }
        return profile.handle ?? "YouTube account"
    }
}
