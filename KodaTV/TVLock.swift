import KodaCore
import SwiftUI

/// What a PIN is being asked for.
struct TVPinRequest: Identifiable {
    enum Purpose { case open, remove, set }
    let profile: KodaProfile
    var purpose: Purpose = .open
    /// What the PIN was wanted for, done once it is right.
    var then: () -> Void = {}
    var id: UUID { profile.id }
}

/// Four digits typed on a row of keys. Setting a PIN asks for it twice.
struct TVPinPad: View {
    let request: TVPinRequest
    var done: () -> Void
    @Environment(TVModel.self) private var model
    @State private var typed = ""
    @State private var first: String?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 36) {
            TVProfileAvatar(profile: request.profile, size: 120)
            Text(title).font(.tv(.title3))
            HStack(spacing: 24) {
                ForEach(0..<ProfileLocks.length, id: \.self) { index in
                    Circle().fill(index < typed.count ? AnyShapeStyle(model.accent.color) : AnyShapeStyle(.tertiary))
                        .frame(width: 22, height: 22)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(typed.count) of \(ProfileLocks.length) digits")
            HStack(spacing: 20) {
                ForEach(1...10, id: \.self) { number in
                    let digit = String(number % 10)
                    Button(digit) { type(digit) }.frame(minWidth: 90)
                }
                Button("Delete", systemImage: "delete.left") { typed = String(typed.dropLast()) }
                    .labelStyle(.iconOnly)
            }
            .focusSection()
            Text(message ?? " ").font(.tv(.callout)).foregroundStyle(.secondary)
        }
    }

    private var title: String {
        switch request.purpose {
        case .open, .remove: "Enter the PIN for \(request.profile.displayName)"
        case .set: first == nil ? "Choose a PIN for \(request.profile.displayName)" : "Enter it again"
        }
    }

    private func type(_ digit: String) {
        guard typed.count < ProfileLocks.length else { return }
        typed += digit
        message = nil
        guard typed.count == ProfileLocks.length else { return }
        let pin = typed
        typed = ""
        switch request.purpose {
        case .open, .remove:
            guard model.locks.opens(pin, for: request.profile.id) else {
                message = "That isn't the PIN. Pairing your iPhone again clears a forgotten one."
                return
            }
            if request.purpose == .remove { model.removeLock(request.profile.id) }
        case .set:
            guard let chosen = first else {
                first = pin
                return
            }
            guard chosen == pin else {
                first = nil
                message = "Those didn't match. Choose again."
                return
            }
            model.setLock(pin, for: request.profile.id)
        }
        request.then()
        done()
    }
}

/// In place of the app while the active profile is locked: its PIN, or another profile.
struct TVLockScreen: View {
    @Environment(TVModel.self) private var model
    @State private var chosen: KodaProfile?

    var body: some View {
        let profile = chosen ?? model.activeProfile
        VStack(spacing: 60) {
            TVPinPad(request: TVPinRequest(profile: profile, then: { model.unlock(into: profile.id) }), done: {})
                .id(profile.id)
            HStack(spacing: 30) {
                ForEach(model.listedProfiles.filter { $0.id != profile.id }) { other in
                    Button(other.displayName, systemImage: "person.crop.circle") {
                        if model.locks.isLocked(other.id) { chosen = other } else { model.unlock(into: other.id) }
                    }
                }
                Button("Guest", systemImage: "person.fill.questionmark") { model.unlockAsGuest() }
            }
            .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
