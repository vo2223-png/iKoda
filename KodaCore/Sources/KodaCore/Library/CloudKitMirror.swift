import CloudKit
import CryptoKit
import Foundation

/// Carries the files of a synced folder through CloudKit, for the devices that cannot share an iCloud
/// Drive folder (the Apple TV). A file is one record in a zone of the private database, so only the
/// listener's own iCloud account can read it.
///
/// Each file has one writer, the device it is named for, so there is nothing to merge here: a device
/// pushes its own files and pulls the others', and `LibrarySync` / `AISync` merge as they do through
/// iCloud Drive. A file is moved only when its checksum differs, so a sync with nothing new downloads
/// no file at all.
public nonisolated struct CloudKitMirror: Sendable {
    public static let defaultContainer = "iCloud.com.vullnetosmani.koda"

    private let containerID: String
    private static let zone = CKRecordZone.ID(zoneName: "KodaSync")
    private static let recordType = "SyncFile"

    /// What an Apple TV's device name starts with, so the devices that share iCloud Drive can tell its
    /// files, which they bring in from CloudKit, from the ones iCloud Drive carries.
    public static let tvPrefix = "tv-"

    public init(container: String = CloudKitMirror.defaultContainer) { containerID = container }

    private var database: CKDatabase { CKContainer(identifier: containerID).privateCloudDatabase }

    /// Whether this device is signed in to iCloud, so the private database can be used.
    public func isAvailable() async -> Bool {
        (try? await CKContainer(identifier: containerID).accountStatus()) == .available
    }

    /// What CloudKit holds for `key`: path, device and checksum of each file, without the files.
    private struct Entry {
        let id: CKRecord.ID
        let path: String
        let sum: String
    }

    private func entries(of key: String) async throws -> [Entry] {
        var found: [Entry] = []
        var token: CKServerChangeToken?
        do {
            while true {
                let changes = try await database.recordZoneChanges(inZoneWith: Self.zone, since: token, desiredKeys: ["key", "path", "sum"])
                for (id, result) in changes.modificationResultsByID {
                    guard case .success(let change) = result, change.record["key"] as? String == key,
                          let path = change.record["path"] as? String, let sum = change.record["sum"] as? String else { continue }
                    found.append(Entry(id: id, path: path, sum: sum))
                }
                token = changes.changeToken
                if !changes.moreComing { return found }
            }
        } catch let error as CKError where error.code == .zoneNotFound {
            return []
        }
    }

    /// The device a file is named for: `ai/ab12.json` is `ab12`.
    private static func device(of path: String) -> String {
        String((path as NSString).lastPathComponent.dropLast(5))
    }

    private static func sum(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Bring the files of `key` that `wanting` accepts (by device) into `folder`, where they differ from
    /// what is there. True when a file was written.
    @discardableResult
    public func pull(key: String, into folder: URL, wanting: @Sendable (String) -> Bool) async throws -> Bool {
        let wanted = try await entries(of: key).filter { wanting(Self.device(of: $0.path)) }
        let stale = wanted.filter { entry in
            let local = SyncFolder.data(at: folder.appending(path: entry.path))
            return local.map(Self.sum(of:)) != entry.sum
        }
        guard !stale.isEmpty else { return false }
        let fetched = try await database.records(for: stale.map(\.id), desiredKeys: ["file"])
        var wrote = false
        for entry in stale {
            guard case .success(let record)? = fetched[entry.id], let url = (record["file"] as? CKAsset)?.fileURL,
                  let data = try? Data(contentsOf: url), Self.sum(of: data) == entry.sum else { continue }
            if SyncFolder.write(data, to: folder.appending(path: entry.path)) { wrote = true }
        }
        return wrote
    }

    /// Upload the files at `paths` (relative to `folder`) that CloudKit does not hold in this form.
    public func push(key: String, from folder: URL, paths: [String]) async throws {
        let held = try await entries(of: key)
        var records: [CKRecord] = []
        for path in paths {
            let url = folder.appending(path: path)
            guard let data = SyncFolder.data(at: url) else { continue }
            let sum = Self.sum(of: data)
            if held.contains(where: { $0.path == path && $0.sum == sum }) { continue }
            let record = CKRecord(recordType: Self.recordType, recordID: CKRecord.ID(recordName: key + "|" + path, zoneID: Self.zone))
            record["key"] = key
            record["path"] = path
            record["sum"] = sum
            record["file"] = CKAsset(fileURL: url)
            records.append(record)
        }
        guard !records.isEmpty else { return }
        _ = try await database.save(CKRecordZone(zoneID: Self.zone))
        let result = try await database.modifyRecords(saving: records, deleting: [], savePolicy: .allKeys)
        for (_, saved) in result.saveResults { _ = try saved.get() }
    }

    // MARK: Transcripts

    /// Transcripts are many, and the same for every profile, so they have a zone of their own: one record per
    /// video, named for it, holding the compressed file `TranscriptShare` makes. Asking for the changes since a
    /// token returns only what is new, so a sync with nothing new reads nothing.
    private static let transcriptZone = CKRecordZone.ID(zoneName: "KodaTranscripts")
    private static let transcriptType = "Transcript"

    /// Most transcripts moved in one go.
    public static let transcriptBatch = 100

    /// Whether an Apple TV has put its files here for `key`, so it is worth sending it transcripts.
    public func hasAppleTV(key: String) async -> Bool {
        ((try? await entries(of: key)) ?? []).contains { Self.device(of: $0.path).hasPrefix(Self.tvPrefix) }
    }

    /// Upload the transcripts in `files` (video to file) not yet in `sent`, and take away those in `sent` that
    /// `files` no longer has. Returns the videos now held, to keep as `sent`.
    public func pushTranscripts(_ files: [String: URL], sent: Set<String>) async throws -> Set<String> {
        let fresh = files.keys.filter { !sent.contains($0) }.sorted().prefix(Self.transcriptBatch)
        let gone = sent.subtracting(files.keys).sorted().prefix(Self.transcriptBatch)
        guard !fresh.isEmpty || !gone.isEmpty else { return sent }
        _ = try await database.save(CKRecordZone(zoneID: Self.transcriptZone))
        let records = fresh.compactMap { video -> CKRecord? in
            guard let url = files[video] else { return nil }
            let record = CKRecord(recordType: Self.transcriptType, recordID: CKRecord.ID(recordName: video, zoneID: Self.transcriptZone))
            record["file"] = CKAsset(fileURL: url)
            return record
        }
        let result = try await database.modifyRecords(saving: records, deleting: gone.map { CKRecord.ID(recordName: $0, zoneID: Self.transcriptZone) },
                                                      savePolicy: .changedKeys)
        var held = sent
        for (id, saved) in result.saveResults { if case .success = saved { held.insert(id.recordName) } }
        for (id, deleted) in result.deleteResults { if case .success = deleted { held.remove(id.recordName) } }
        return held
    }

    /// What changed in the transcripts since `token` (nil: from the start), at most `limit` at a time.
    public struct TranscriptChanges: Sendable {
        public var files: [String: Data] = [:]
        public var removed: [String] = []
        /// Where to carry on from, to keep as the next `token`.
        public var token: Data?
        public var more = false
    }

    public func pullTranscripts(since token: Data?, limit: Int = CloudKitMirror.transcriptBatch) async throws -> TranscriptChanges {
        let from = token.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0) }
        let changes: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, Error>],
                      deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
        do {
            changes = try await database.recordZoneChanges(inZoneWith: Self.transcriptZone, since: from, desiredKeys: ["file"], resultsLimit: limit)
        } catch let error as CKError where error.code == .zoneNotFound {
            return TranscriptChanges(token: token)
        } catch let error as CKError where error.code == .changeTokenExpired && from != nil {
            return try await pullTranscripts(since: nil, limit: limit)
        }
        var result = TranscriptChanges()
        for (id, change) in changes.modificationResultsByID {
            guard case .success(let modification) = change, let url = (modification.record["file"] as? CKAsset)?.fileURL,
                  let data = try? Data(contentsOf: url) else { continue }
            result.files[id.recordName] = data
        }
        result.removed = changes.deletions.map(\.recordID.recordName)
        result.token = try? NSKeyedArchiver.archivedData(withRootObject: changes.changeToken, requiringSecureCoding: true)
        result.more = changes.moreComing
        return result
    }
}
