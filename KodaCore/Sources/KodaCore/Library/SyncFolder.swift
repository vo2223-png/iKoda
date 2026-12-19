import Foundation

/// Reading and writing the files of a folder iCloud syncs. Each device writes only its own files, so
/// iCloud never has two writers for one file; a file another device wrote may still be on its way, in
/// which case it is asked for and read the next time.
nonisolated enum SyncFolder {
    /// The files in `folder` whose names end in `suffix`, as URLs that can be read now. A file iCloud
    /// has not brought down yet is asked for and left out until it has.
    static func files(in folder: URL, suffix: String) -> [URL] {
        let manager = FileManager.default
        var urls: [URL] = []
        for name in ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
            // Not downloaded yet, iCloud shows ".name.icloud" in its place.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                try? manager.startDownloadingUbiquitousItem(at: folder.appending(path: String(name.dropFirst().dropLast(7))))
                continue
            }
            guard name.hasSuffix(suffix) else { continue }
            let url = folder.appending(path: name)
            if let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus,
               status != .current {
                try? manager.startDownloadingUbiquitousItem(at: url)
                continue
            }
            urls.append(url)
        }
        return urls
    }

    static func data(at url: URL) -> Data? {
        var data: Data?
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { data = try? Data(contentsOf: $0) }
        return data
    }

    /// Every other device's `<device>.json` in `folder`, decoded.
    static func read<T: Decodable>(_ type: T.Type, in folder: URL, except device: String) -> [T] {
        files(in: folder, suffix: ".json").compactMap { url in
            guard url.lastPathComponent != device + ".json", let data = data(at: url) else { return nil }
            return try? JSONDecoder().decode(T.self, from: data)
        }
    }

    @discardableResult
    static func write(_ data: Data, to url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var written = false
        var failure: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &failure) {
            written = (try? data.write(to: $0, options: .atomic)) != nil
        }
        return written && failure == nil
    }

    /// `value` as this device's `<device>.json` in `folder`; left alone when it would say what the file
    /// already says, so iCloud has nothing to upload.
    @discardableResult
    static func write<T: Encodable>(_ value: T, as device: String, in folder: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(value) else { return false }
        let url = folder.appending(path: device + ".json")
        if let existing = try? Data(contentsOf: url), existing == data { return true }
        return write(data, to: url)
    }
}
