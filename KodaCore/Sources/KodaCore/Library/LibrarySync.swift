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

    /// This device's name for itself in the synced folder.
    public var device: String { deviceID }

    /// What this device remembers of its last sync, kept here as the library changes so a thing removed
    /// and added again before the next sync is told from one that was never removed. Nil until the
    /// first sync, which makes it.
    @ObservationIgnored private var ledger: SyncLedger?
    @ObservationIgnored private var ledgerDirectory: URL?
    @ObservationIgnored private var noting: Task<Void, Never>?

    /// `deviceID` names this device's file; keep it the same from one launch to the next.
    public init(library: Library, deviceID: String) {
        self.library = library
        self.deviceID = deviceID
        library.onSaved = { [weak self] in self?.noteChange() }
    }

    /// The ledger of the profile the library holds now, read from its file the first time.
    private func currentLedger() -> SyncLedger? {
        guard let directory = library.directory else { return nil }
        if ledgerDirectory != directory {
            ledgerDirectory = directory
            ledger = (try? Data(contentsOf: directory.appending(path: Self.ledgerName))).flatMap { try? JSONDecoder().decode(SyncLedger.self, from: $0) }
        }
        return ledger
    }

    /// The library changed: a moment later, note what was added and removed, so each is stamped when it
    /// happened and not when the next sync finds it.
    private func noteChange() {
        guard noting == nil, status != .idle else { return }
        noting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.noting = nil
            self?.noteNow()
        }
    }

    func noteNow(now: Date = Date()) {
        guard !isRunning, status != .idle, let known = currentLedger(), let directory = library.directory else { return }
        var merge = SyncMerge(local: library.syncState, ledger: known, remotes: [], now: now)
        merge.stamp()
        guard merge.ledger != known else { return }
        ledger = merge.ledger
        let file = directory.appending(path: Self.ledgerName)
        let kept = merge.ledger
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(kept) { try? data.write(to: file, options: .atomic) }
        }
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
        forgetSyncs(in: directory)
        try? FileManager.default.removeItem(at: backupFile)
    }

    private func forgetSyncs(in directory: URL) {
        try? FileManager.default.removeItem(at: directory.appending(path: Self.ledgerName))
        ledger = nil
        ledgerDirectory = nil
        status = .idle
    }

    // MARK: Earlier copies

    public struct DatedBackup: Identifiable, Equatable, Sendable {
        public let date: Date
        public let url: URL
        public var id: URL { url }
    }

    /// A copy of the library is kept each day sync runs, this many days back.
    static let copiesKept = 7

    private static let dayFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    private var copiesFolder: URL? { library.directory?.appending(path: "Sync Backups") }

    /// The daily copies, newest first.
    public var datedBackups: [DatedBackup] {
        guard let folder = copiesFolder else { return [] }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
        return names.compactMap { name -> DatedBackup? in
            Self.dayFormat.date(from: String(name.dropLast(5))).map { DatedBackup(date: $0, url: folder.appending(path: name)) }
        }.sorted { $0.date > $1.date }
    }

    /// Put the library back as it was on that day, and forget what was synced, as Undo First Sync does:
    /// sync is turned off by the caller, and turning it on again starts as a new device would.
    public func restore(_ copy: DatedBackup) throws {
        guard let directory = library.directory else { return }
        try library.restore(from: Data(contentsOf: copy.url))
        forgetSyncs(in: directory)
    }

    /// Today's copy, made before the first merge of the day, so a merge gone wrong never costs more than
    /// a day, and the oldest beyond a week go.
    private func keepDailyCopy(now: Date) {
        guard let folder = copiesFolder else { return }
        let name = Self.dayFormat.string(from: now) + ".json"
        let file = folder.appending(path: name)
        if !FileManager.default.fileExists(atPath: file.path), let data = library.backupData(at: now) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        for old in datedBackups.dropFirst(Self.copiesKept) { try? FileManager.default.removeItem(at: old.url) }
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
        let hadLedger = currentLedger() != nil

        // The reading is the slow part: other devices' files, which iCloud may still be bringing down.
        let remotes = await Task.detached(priority: .utility) { Self.readRemotes(in: folder, except: device) }.value

        // Another profile may have been opened while the files were read; its library is not this one's.
        guard library.directory == directory else {
            status = .idle
            return
        }
        // From here to the adoption there is no suspension, so nothing the listener does can fall between.
        if !hadLedger, let backup = library.backupData(at: now) {
            let file = directory.appending(path: Self.backupName)
            if !FileManager.default.fileExists(atPath: file.path) { try? backup.write(to: file, options: .atomic) }
        }
        keepDailyCopy(now: now)
        var merge = SyncMerge(local: library.syncState, ledger: ledger ?? SyncLedger(), remotes: remotes, now: now)
        merge.run()
        library.adopt(merge.state)
        library.flush()
        ledger = merge.ledger
        ledgerDirectory = directory
        let file = SyncFile(device: device, written: now, present: merge.ledger.present, gone: merge.ledger.gone,
                            snapshot: merge.state.snapshot, history: merge.state.history)
        let ledger = merge.ledger
        let written = await Task.detached(priority: .utility) { () -> Bool in
            if let data = try? JSONEncoder().encode(ledger) { try? data.write(to: ledgerFile, options: .atomic) }
            return Self.write(file, to: folder)
        }.value
        status = written ? .synced(now) : .unavailable("Couldn't write to iCloud.")
    }

    /// `key` as a name that is safe in a folder and in a CloudKit record name.
    public nonisolated static func safeName(_ key: String) -> String {
        String(key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" })
    }

    /// The folder iCloud syncs for `key`, or nil without iCloud: signed out, iCloud Drive off for Koda,
    /// or an app signed without the capability. Asks the system off the main thread, which it may take a while to answer.
    public nonisolated static func iCloudFolder(key: String) async -> URL? {
        let safe = safeName(key)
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
        SyncFolder.read(SyncFile.self, in: folder, except: device).filter { $0.format == 1 }
    }

    nonisolated private static func write(_ file: SyncFile, to folder: URL) -> Bool {
        SyncFolder.write(file, as: file.device, in: folder)
    }
}
