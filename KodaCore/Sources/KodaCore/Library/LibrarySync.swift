import Foundation
import Observation

/// Keeps one profile's library the same on every device it is on, through a folder iCloud syncs.
///
/// Each device writes one file there (`<device>.json`, `SyncFile`) and only reads the others', so
/// iCloud never has two writers for one file. A sync reads the others, merges them into the library
/// (`SyncMerge`), and writes this device's file again. Before the first one on a device, the library
/// as it was is saved beside it, so a merge can always be undone with Restore from Backup.
@MainActor
@Observable
public final class LibrarySync {
    public enum Status: Equatable, Sendable {
        case idle
        case syncing
        case synced(Date)
        /// Why it could not: no iCloud, or a folder that would not write.
        case unavailable(String)
    }

    public private(set) var status: Status = .idle

    private let library: Library
    private let deviceID: String
    private var isRunning = false

    /// `deviceID` names this device's file; keep it the same from one launch to the next.
    public init(library: Library, deviceID: String) {
        self.library = library
        self.deviceID = deviceID
    }

    public func setUnavailable(_ reason: String) { status = .unavailable(reason) }
    public func reset() { status = .idle }

    /// The library as it was before the first sync on this device, if that was kept.
    private var backupFile: URL? { library.directory?.appending(path: Self.backupName) }
    public var hasBackup: Bool { backupFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// Put the library back as it was before the first sync, and forget what was synced: turning sync on
    /// again afterwards starts as a new device would, so nothing here counts as removed.
    public func restoreBackup() throws {
        guard let backupFile, let directory = library.directory else { return }
        try library.restore(from: Data(contentsOf: backupFile))
        try? FileManager.default.removeItem(at: directory.appending(path: Self.ledgerName))
        try? FileManager.default.removeItem(at: backupFile)
        status = .idle
    }

    /// Merge with what the other devices wrote in `folder`, then write this device's file there.
    public func sync(in folder: URL, now: Date = Date()) async {
        guard !isRunning, let directory = library.directory else { return }
        isRunning = true
        defer { isRunning = false }
        status = .syncing
        library.flush()
        let device = deviceID
        let ledgerFile = directory.appending(path: Self.ledgerName)

        // The reading is the slow part: other devices' files, which iCloud may still be bringing down.
        let read = await Task.detached(priority: .utility) { () -> (remotes: [SyncFile], ledger: SyncLedger?) in
            let ledger = (try? Data(contentsOf: ledgerFile)).flatMap { try? JSONDecoder().decode(SyncLedger.self, from: $0) }
            return (Self.readRemotes(in: folder, except: device), ledger)
        }.value

        // Another profile may have been opened while the files were read; its library is not this one's.
        guard library.directory == directory else {
            status = .idle
            return
        }
        // From here to the adoption there is no suspension, so nothing the listener does can fall between.
        if read.ledger == nil, let backup = library.backupData(at: now) {
            let file = directory.appending(path: Self.backupName)
            if !FileManager.default.fileExists(atPath: file.path) { try? backup.write(to: file, options: .atomic) }
        }
        var merge = SyncMerge(local: library.syncState, ledger: read.ledger ?? SyncLedger(), remotes: read.remotes, now: now)
        merge.run()
        library.adopt(merge.state)
        library.flush()
        let file = SyncFile(device: device, written: now, present: merge.ledger.present, gone: merge.ledger.gone,
                            snapshot: merge.state.snapshot, history: merge.state.history)
        let ledger = merge.ledger
        let written = await Task.detached(priority: .utility) { () -> Bool in
            if let data = try? JSONEncoder().encode(ledger) { try? data.write(to: ledgerFile, options: .atomic) }
            return Self.write(file, to: folder)
        }.value
        status = written ? .synced(now) : .unavailable("Couldn't write to iCloud.")
    }

    /// The folder iCloud syncs for `key`, or nil without iCloud: signed out, iCloud Drive off for Koda,
    /// or an app signed without the capability. Asks the system off the main thread, which it may take a while to answer.
    public nonisolated static func iCloudFolder(key: String) async -> URL? {
        let safe = String(key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" })
        return await Task.detached(priority: .utility) { () -> URL? in
            guard let root = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { return nil }
            let folder = root.appending(path: "Sync/\(safe)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }.value
    }

    nonisolated static let ledgerName = "SyncLedger.json"
    nonisolated static let backupName = "Before iCloud Sync.json"

    // MARK: Files

    nonisolated private static func readRemotes(in folder: URL, except device: String) -> [SyncFile] {
        let manager = FileManager.default
        var files: [SyncFile] = []
        for name in ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
            // A file iCloud has not brought down yet is a ".name.icloud" stand-in: ask for it, read it next time.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                try? manager.startDownloadingUbiquitousItem(at: folder.appending(path: String(name.dropFirst().dropLast(7))))
                continue
            }
            guard name.hasSuffix(".json"), name != device + ".json" else { continue }
            let url = folder.appending(path: name)
            if let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus,
               status != .current {
                try? manager.startDownloadingUbiquitousItem(at: url)
                continue
            }
            var data: Data?
            var failure: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { data = try? Data(contentsOf: $0) }
            if let data, let file = try? JSONDecoder().decode(SyncFile.self, from: data), file.format == 1 { files.append(file) }
        }
        return files
    }

    nonisolated private static func write(_ file: SyncFile, to folder: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(file) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var written = false
        var failure: NSError?
        NSFileCoordinator().coordinate(writingItemAt: folder.appending(path: file.device + ".json"), options: .forReplacing, error: &failure) {
            written = (try? data.write(to: $0, options: .atomic)) != nil
        }
        return written && failure == nil
    }
}
