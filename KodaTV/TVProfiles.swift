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
    @State private var asking: TVPinRequest?

    var body: some View {
        List {
            Section {
                ForEach(model.listedProfiles) { profile in
                    Button {
                        unlocked(profile, ifDifferent: true) { model.switchProfile(to: profile.id) }
                    } label: {
                        HStack(spacing: 28) {
                            TVProfileAvatar(profile: profile)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(profile.displayName)
                                Text(detail(profile)).font(.tv(.caption)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.locks.isLocked(profile.id) { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                            if profile.id == model.roster.activeID { Image(systemName: "checkmark") }
                        }
                    }
                    .contextMenu {
                        if model.locks.isLocked(profile.id) {
                            Button("Remove PIN", systemImage: "lock.open") { asking = TVPinRequest(profile: profile, purpose: .remove) }
                        } else {
                            Button("Set PIN", systemImage: "lock") { asking = TVPinRequest(profile: profile, purpose: .set) }
                        }
                        if profile.isSignedIn {
                            Button("Remove YouTube Sign-In", role: .destructive) { unlocked(profile) { model.signOut(profile.id) } }
                        }
                        if model.listedProfiles.count > 1 {
                            Button("Remove Profile", role: .destructive) { unlocked(profile) { model.remove(profile.id) } }
                        }
                    }
                }
            } footer: {
                Text("Profiles come from your iPhone: pair again to bring more. Hold Select on a profile to give it a PIN, or to remove its YouTube sign-in or the profile itself. The one in use has its own PIN button below. A PIN is asked when Koda opens and when the profile is chosen. Removing a sign-in here doesn't sign the account out on your iPhone.")
            }
            if !model.isGuest {
                let active = model.activeProfile
                Section {
                    if model.locks.isLocked(active.id) {
                        Button("Remove PIN", systemImage: "lock.open") { asking = TVPinRequest(profile: active, purpose: .remove) }
                    } else {
                        Button("Set a PIN for \(active.displayName)", systemImage: "lock") { asking = TVPinRequest(profile: active, purpose: .set) }
                    }
                }
            }
            Section {
                Button { model.becomeGuest() } label: {
                    HStack(spacing: 28) {
                        Image(systemName: "person.fill.questionmark").font(.tv(.title2)).frame(width: 84, height: 84)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Guest")
                            Text("No account, and nothing kept in any history").font(.tv(.caption)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.isGuest { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        .navigationTitle("Profiles")
        .fullScreenCover(item: $asking) { request in
            TVPinPad(request: request) { asking = nil }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(TVPageBackground())
        }
    }

    /// Does `action` at once for a profile with no PIN, or once its PIN is given.
    private func unlocked(_ profile: KodaProfile, ifDifferent: Bool = false, _ action: @escaping () -> Void) {
        if model.locks.isLocked(profile.id), !(ifDifferent && profile.id == model.roster.activeID) {
            asking = TVPinRequest(profile: profile, then: action)
        } else {
            action()
        }
    }

    private func detail(_ profile: KodaProfile) -> String {
        guard profile.isSignedIn else { return "No YouTube account" }
        if profile.isExpired { return "YouTube sign-in ended. Sign in again on your iPhone, then pair again." }
        return profile.handle ?? "YouTube account"
    }
}
