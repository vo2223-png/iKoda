import Foundation

/// What a device remembers of the transcripts it moves through CloudKit (`CloudKitMirror`), kept
/// beside its transcript index.
public nonisolated enum TranscriptCloud {
    /// The videos this device has uploaded, so it uploads each once, and takes it away again when its
    /// own transcript of the video is gone.
    public static func sent(in directory: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: directory.appending(path: "CloudTranscripts.sent")),
              let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }

    public static func setSent(_ ids: Set<String>, in directory: URL) {
        guard let data = try? JSONEncoder().encode(ids.sorted()) else { return }
        try? data.write(to: directory.appending(path: "CloudTranscripts.sent"), options: .atomic)
    }

    /// Where the last pull stopped, so the next asks only for what changed since.
    public static func token(in directory: URL) -> Data? {
        try? Data(contentsOf: directory.appending(path: "CloudTranscripts.token"))
    }

    public static func setToken(_ token: Data?, in directory: URL) {
        let url = directory.appending(path: "CloudTranscripts.token")
        if let token { try? token.write(to: url, options: .atomic) } else { try? FileManager.default.removeItem(at: url) }
    }
}
