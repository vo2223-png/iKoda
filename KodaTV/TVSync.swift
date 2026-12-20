import KodaCore
import SwiftUI

/// Keeping the active profile level with the listener's other devices. An Apple TV has no iCloud Drive, so
/// its files travel through CloudKit (`CloudKitMirror`); what is in them is merged by the same
/// `LibrarySync` and `AISync` the iPhone uses, so a removal on one device reaches the others.
extension TVModel {
    private static let syncInterval: Duration = .seconds(300)

    /// Names this Apple TV's files. Kept in the defaults, which tvOS keeps, so clearing the caches does
    /// not make it a new device.
    static var syncDevice: String {
        let key = "tv.sync.device"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = CloudKitMirror.tvPrefix + UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    /// Sync now, and again every few minutes while the app is open.
    func startSync() {
        guard syncLoop == nil else { return }
        syncLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.syncOnce()
                try? await Task.sleep(for: Self.syncInterval)
            }
        }
    }

    func stopSync() {
        syncLoop?.cancel()
        syncLoop = nil
        librarySync.reset()
        syncStatus = "Waiting to sync."
    }

    /// A sync as the app comes to the front, so what changed while it was away is here at once.
    func syncSoon() {
        guard syncsWithICloud else { return }
        Task { await syncOnce() }
    }

    func syncOnce() async {
        guard syncsWithICloud, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let mirror = CloudKitMirror()
        guard await mirror.isAvailable() else {
            syncStatus = "iCloud isn't available. Sign in to iCloud in Settings on this Apple TV."
            return
        }
        let profile = roster.active
        let key = profile.syncKey
        let device = Self.syncDevice
        let folder = directory.appending(path: "CloudSync/\(key)")
        do {
            syncStatus = "Syncing…"
            try await mirror.pull(key: key, into: folder, wanting: { $0 != device })
            guard roster.activeID == profile.id else { return }
            await librarySync.sync(in: folder)
            // The summaries are held in memory while one is made; a merge waits for that to finish.
            if summarizing.isEmpty {
                let profileFolder = self.profileFolder
                let changed = await Task.detached(priority: .utility) { AISync.sync(directory: profileFolder, folder: folder, device: device) }.value
                if changed, roster.activeID == profile.id { reloadDigests() }
            }
            try await mirror.push(key: key, from: folder, paths: [device + ".json", "ai/" + device + ".json"])
            syncStatus = "Synced \(Date().formatted(.relative(presentation: .named)))."
        } catch {
            syncStatus = "Couldn't sync with iCloud: \(error.localizedDescription)"
        }
    }
}
