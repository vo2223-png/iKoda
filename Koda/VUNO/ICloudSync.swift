import KodaCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// iCloud sync of a profile's library between the listener's devices: which profiles have it on, when it
/// runs, and the lines Settings shows about it. The merging itself is `LibrarySync` in KodaCore.
extension AppModel {
    nonisolated private static let syncProfilesKey = "koda.sync.profiles"
    private static let syncInterval: Duration = .seconds(90)

    /// What a video's progress calls this device, so another can say "Continue on iPad".
    static var deviceName: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.model
        #endif
    }

    nonisolated static func savedSyncProfiles() -> Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: syncProfilesKey) ?? []).compactMap(UUID.init))
    }

    /// Names this device's file in the synced folder. Kept in a file left out of device backups, not in
    /// the defaults, so restoring a backup onto a new iPad doesn't give it the phone's name.
    static func syncDeviceID(in directory: URL) -> String {
        var file = directory.appending(path: "sync-device-id")
        if let id = try? String(contentsOf: file, encoding: .utf8), !id.isEmpty { return id }
        let id = UUID().uuidString
        try? id.write(to: file, atomically: true, encoding: .utf8)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
        return id
    }

    var syncsWithICloud: Bool { syncedProfiles.contains(roster.activeID) }

    func setSyncsWithICloud(_ on: Bool) {
        if on { syncedProfiles.insert(roster.activeID) } else { syncedProfiles.remove(roster.activeID) }
        UserDefaults.standard.set(syncedProfiles.map(\.uuidString), forKey: Self.syncProfilesKey)
        if on {
            syncSoon()
        } else {
            sync.reset()
            if syncedProfiles.isEmpty {
                syncLoop?.cancel()
                syncLoop = nil
            }
        }
    }

    /// Sync now, and keep syncing every minute or so while the app is open. Called as the app is
    /// opened and left, and when a profile is switched to.
    func syncSoon() {
        guard syncsWithICloud else { return }
        if syncLoop == nil {
            syncLoop = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.syncInterval)
                    await self?.syncOnce()
                }
            }
        }
        Task { await syncOnce() }
    }

    /// A signed-in profile is the same on every device by its account; the others share one folder.
    private static func syncKey(of profile: KodaProfile) -> String { profile.syncKey }

    /// Where the transcripts the devices have read are shared, when this profile syncs.
    func transcriptShareFolder() async -> URL? {
        guard syncsWithICloud else { return nil }
        return await LibrarySync.iCloudFolder(key: Self.syncKey(of: roster.active))
    }

    private func syncOnce() async {
        guard syncsWithICloud else { return }
        let profile = roster.active
        guard let folder = await LibrarySync.iCloudFolder(key: Self.syncKey(of: profile)) else {
            sync.setUnavailable("iCloud isn't available. Sign in to iCloud in Settings and allow Koda in iCloud Drive.")
            return
        }
        guard roster.activeID == profile.id else { return }
        await sync.sync(in: folder)
        await syncExtras(in: folder, of: profile.id)
        await bridgeToAppleTV(folder: folder, key: profile.syncKey)
    }

    /// An Apple TV has no iCloud Drive, so it meets the other devices in CloudKit: this device puts its
    /// own files there and brings an Apple TV's files into the folder its other devices share.
    private func bridgeToAppleTV(folder: URL, key: String) async {
        let device = sync.device
        let mirror = CloudKitMirror()
        guard await mirror.isAvailable() else { return }
        _ = try? await mirror.pull(key: key, into: folder, wanting: { $0.hasPrefix(CloudKitMirror.tvPrefix) })
        try? await mirror.push(key: key, from: folder, paths: [device + ".json", "ai/" + device + ".json"])
        await sendTranscripts(to: mirror, folder: folder, key: key)
    }

    /// The transcripts this device has read, for an Apple TV to have without asking YouTube. Only once a TV
    /// has joined, so nobody's iCloud holds them for nothing.
    private func sendTranscripts(to mirror: CloudKitMirror, folder: URL, key: String) async {
        guard let directory = library.directory, await mirror.hasAppleTV(key: key) else { return }
        let device = sync.device
        let files = await Task.detached(priority: .utility) { TranscriptShare.ownFiles(in: folder, device: device) }.value
        let sent = TranscriptCloud.sent(in: directory)
        guard let held = try? await mirror.pushTranscripts(files, sent: sent), held != sent else { return }
        TranscriptCloud.setSent(held, in: directory)
    }

    /// What is not the library: the text the AI made, the transcripts and the settings.
    private func syncExtras(in folder: URL, of profile: UUID) async {
        guard let directory = library.directory else { return }
        let device = sync.device
        // The summaries are held in memory while they are made; a merge waits for that to finish.
        if !digests.isRunning, !chapterDigests.isRunning {
            let changed = await Task.detached(priority: .utility) { AISync.sync(directory: directory, folder: folder, device: device) }.value
            if changed, roster.activeID == profile {
                await digests.load(directory)
                await chapterDigests.load(directory)
            }
        }
        await Task.detached(priority: .utility) { TranscriptShare.export(from: directory, to: folder, device: device) }.value
        await syncSettings(device: device)
    }

    private static let settingsLedgerKey = "koda.sync.settingsLedger"

    /// The settings of a listener are the same for every profile, so they have one folder of their own.
    private func syncSettings(device: String) async {
        guard let folder = await LibrarySync.iCloudFolder(key: "settings") else { return }
        let current = settings.syncValues()
        let ledger = UserDefaults.standard.data(forKey: Self.settingsLedgerKey).flatMap { try? JSONDecoder().decode(SettingsLedger.self, from: $0) } ?? SettingsLedger()
        let result = await Task.detached(priority: .utility) {
            SettingsSync.sync(current: current, ledger: ledger, folder: folder, device: device)
        }.value
        // Something changed here while the files were read is left for the next sync, which finds it newer.
        let now = settings.syncValues()
        settings.applySynced(result.apply.filter { now[$0.key] == current[$0.key] })
        if let data = try? JSONEncoder().encode(result.ledger) { UserDefaults.standard.set(data, forKey: Self.settingsLedgerKey) }
    }
}

extension LibrarySync.Status {
    var line: String {
        switch self {
        case .idle: "Waiting to sync."
        case .syncing: "Syncing…"
        case .synced(let date): "Synced \(date.formatted(.relative(presentation: .named)))."
        case .unavailable(let reason): reason
        }
    }
}

/// The switch and what it says, for the iPhone's Back Up and Restore screen.
struct ICloudSyncSection: View {
    @Environment(AppModel.self) private var app
    @State private var confirmingUndo = false
    @State private var failure: String?

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { app.syncsWithICloud }, set: { app.setSyncsWithICloud($0) })) {
                Label("Sync with iCloud", systemImage: "icloud")
            }
            if app.syncsWithICloud {
                Text(app.sync.status.line)
                    .foregroundStyle(.secondary)
            }
            if app.syncsWithICloud {
                EarlierCopiesMenu(title: "Restore an Earlier Copy…")
            }
            if app.sync.hasBackup {
                Button("Undo First Sync…", role: .destructive) { confirmingUndo = true }
            }
        } footer: {
            Text(ICloudSyncSection.explanation)
        }
        .confirmationDialog("Put your library back as it was before iCloud sync?", isPresented: $confirmingUndo, titleVisibility: .visible) {
            Button("Restore Library", role: .destructive) { undo() }
        } message: {
            Text("Everything added since is lost on this device, and sync turns off for this profile.")
        }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func undo() {
        do {
            app.setSyncsWithICloud(false)
            try app.sync.restoreBackup()
        } catch {
            failure = error.localizedDescription
        }
    }

    static let explanation = "Keeps this profile the same on your iPhone, iPad and Mac: likes, saved albums and playlists, playlists you made, history, watched videos and where you left them, saved moments and what you asked not to see. The summaries, chapter lines and comment insights come along, and a transcript one device has read is shared, so the others don't read it again. Your theme and most settings follow too, but not ones that suit a single device, like where the player sits. Removing something on one removes it on the others. A copy of the library is kept each day for a week, and Undo First Sync puts it back as it was before the first sync."
}

/// The daily copies of the library kept while it syncs: pick a day to put the library back as it was.
/// Sync turns off for the profile, as with Undo First Sync; turning it on again starts as a new device.
struct EarlierCopiesMenu: View {
    let title: LocalizedStringKey
    @Environment(AppModel.self) private var app
    @State private var copies: [LibrarySync.DatedBackup] = []
    @State private var restoring: LibrarySync.DatedBackup?
    @State private var failure: String?

    var body: some View {
        Menu(title) {
            ForEach(copies) { copy in
                Button(copy.date.formatted(.dateTime.weekday(.wide).day().month(.wide))) { restoring = copy }
            }
        }
        .disabled(copies.isEmpty)
        .task(id: app.sync.status) { copies = app.sync.datedBackups }
        .confirmationDialog("Put your library back as it was?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            titleVisibility: .visible, presenting: restoring) { copy in
            Button("Restore \(copy.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))", role: .destructive) {
                do {
                    app.setSyncsWithICloud(false)
                    try app.sync.restore(copy)
                } catch {
                    failure = error.localizedDescription
                }
            }
        } message: { _ in
            Text("Everything added since is lost on this device, and sync turns off for this profile.")
        }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}
