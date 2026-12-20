import Foundation

/// Transcripts shared between a listener's devices through iCloud, so a video one device has read is
/// not read again on the others: it costs YouTube nothing and does not count toward the day's limit.
///
/// One compressed file per video, in a folder named for the device that read it
/// (`transcripts/<device>/<video>.lzfse`). A device writes only its own, and reads the others'.
public nonisolated enum TranscriptShare {
    private static let suffix = ".lzfse"

    private static func place(_ folder: URL, device: String) -> URL {
        folder.appending(path: "transcripts").appending(path: device)
    }

    /// Where the other devices keep theirs, by device.
    private static func others(in folder: URL, except device: String) -> [URL] {
        let root = folder.appending(path: "transcripts")
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
            .filter { $0 != device && !$0.hasPrefix(".") }
            .map { root.appending(path: $0) }
    }

    private static func id(of url: URL) -> String { String(url.lastPathComponent.dropLast(suffix.count)) }

    /// The ids that other devices have shared, with where.
    private static func shared(in folder: URL, except device: String) -> [String: URL] {
        var found: [String: URL] = [:]
        for place in others(in: folder, except: device) {
            for url in SyncFolder.files(in: place, suffix: suffix) where found[id(of: url)] == nil { found[id(of: url)] = url }
        }
        return found
    }

    /// Put into `directory`'s index the transcripts among `ids` that other devices have shared, up to
    /// `limit` at a time. Returns the ids it took. Blocking, for a background thread.
    public static func importShared(_ ids: Set<String>, from folder: URL, except device: String, into directory: URL,
                                    limit: Int = 300) -> Set<String> {
        var taken = Set<String>()
        for (video, url) in shared(in: folder, except: device).sorted(by: { $0.key < $1.key }) where ids.contains(video) {
            guard taken.count < limit else { break }
            guard let data = SyncFolder.data(at: url), take(data, expecting: video, into: directory) else { continue }
            taken.insert(video)
        }
        return taken
    }

    /// Put one shared transcript (a compressed file's bytes) into `directory`'s index. False when it is
    /// not a transcript of `id`.
    @discardableResult
    public static func take(_ data: Data, expecting id: String, into directory: URL) -> Bool {
        guard let raw = try? (data as NSData).decompressed(using: .lzfse),
              let transcript = try? JSONDecoder().decode(IndexedTranscript.self, from: raw as Data),
              transcript.video.id == id else { return false }
        TranscriptIndex.save(transcript, in: directory)
        return true
    }

    /// The transcripts this device has shared, by video: what an Apple TV, which has no iCloud Drive,
    /// is sent through CloudKit.
    public static func ownFiles(in folder: URL, device: String) -> [String: URL] {
        Dictionary(uniqueKeysWithValues: SyncFolder.files(in: place(folder, device: device), suffix: suffix).map { (id(of: $0), $0) })
    }

    /// Share what this device has read and no device shares yet (up to `limit`), and take away what it
    /// shared of a video it no longer keeps, so clearing the history clears it from iCloud too.
    /// Returns how many it wrote. Blocking, for a background thread.
    @discardableResult
    public static func export(from directory: URL, to folder: URL, device: String, limit: Int = 200) -> Int {
        let mine = place(folder, device: device)
        let kept = TranscriptIndex.indexedIds(in: directory)
        let ownFiles = SyncFolder.files(in: mine, suffix: suffix)
        for url in ownFiles where !kept.contains(id(of: url)) { try? FileManager.default.removeItem(at: url) }
        let held = Set(ownFiles.map(id(of:))).union(shared(in: folder, except: device).keys)
        var written = 0
        for video in kept.sorted() where !held.contains(video) {
            guard written < limit else { break }
            guard let known = TranscriptIndex.video(video, in: directory),
                  let passages = TranscriptIndex.passages(of: video, in: directory),
                  let json = try? JSONEncoder().encode(IndexedTranscript(video: known, passages: passages)),
                  let packed = try? (json as NSData).compressed(using: .lzfse) else { continue }
            if SyncFolder.write(packed as Data, to: mine.appending(path: video + suffix)) { written += 1 }
        }
        return written
    }
}
