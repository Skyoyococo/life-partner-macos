import Darwin
import Foundation

/// Small metadata samples only. Never open file contents until a person selects an action.
public struct Arrival: Equatable, Sendable, Identifiable {
    public let url: URL
    public let inode: ino_t
    public let device: dev_t
    public let bytes: Int64
    public let modified: Date
    public var id: URL { url }
    public static func eligible(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        guard !name.hasPrefix("."), !name.hasPrefix("~$"), !name.hasSuffix("~"), !name.isEmpty else {
            return false
        }
        return ![
            "part", "crdownload", "tmp", "temp", "download", "partial", "aria2", "!qb", "opdownload", "filepart",
            "icloud", "partdownload", "downloadfile",
        ].contains(url.pathExtension.lowercased())
    }
    public init?(_ url: URL) {
        guard url.isFileURL, Self.eligible(url) else { return nil }
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
            (s.st_flags & UInt32(UF_HIDDEN)) == 0
        else { return nil }
        self.url = url.standardizedFileURL
        inode = s.st_ino
        device = s.st_dev
        bytes = s.st_size
        modified = Date(
            timeIntervalSince1970: Double(s.st_mtimespec.tv_sec) + Double(s.st_mtimespec.tv_nsec) / 1e9)
    }
    public static func scan(_ folder: URL, limit: Int = 4096) throws -> [Arrival] {
        var errorFound: Error?
        guard
            let list = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [],
                options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants, .skipsHiddenFiles],
                errorHandler: { _, error in
                    errorFound = error
                    return false
                })
        else { throw CocoaError(.fileReadNoPermission) }
        var result = [Arrival]()
        for case let url as URL in list {
            try Task.checkCancellation()
            if let item = Arrival(url) {
                guard result.count < limit else { throw CocoaError(.fileReadTooLarge) }
                result.append(item)
            }
        }
        if let errorFound { throw errorFound }
        return result
    }
}

/// First scan establishes a baseline. Later, changes to existing files alone never alert.
/// Re-check only candidates. Long downloads can keep growing without re-enumerating a folder.
public struct ArrivalTracker: Sendable {
    private var known = [URL: Arrival]()
    private var pending = [URL: Arrival]()
    public init() {}
    public var candidates: [Arrival] { Array(pending.values) }
    public mutating func observe(_ snapshot: [Arrival], initial: Bool = false) {
        let items = Dictionary(snapshot.map { ($0.url, $0) }, uniquingKeysWith: { _, new in new })
        if initial {
            pending.removeAll()
        } else {
            pending = pending.filter { items[$0.key] != nil }
            for (url, sample) in items
            where known[url]?.inode != sample.inode || known[url]?.device != sample.device {
                pending[url] = sample
            }
        }
        known = items
    }
    public mutating func verify(_ earlier: Arrival, now: Arrival?) -> Bool {
        guard let sample = pending[earlier.url], sample == earlier else { return false }
        guard let now, now.url == earlier.url else {
            pending.removeValue(forKey: earlier.url)
            known.removeValue(forKey: earlier.url)
            return false
        }
        known[earlier.url] = now
        if earlier != now {
            pending[earlier.url] = now
            return false
        }
        pending.removeValue(forKey: earlier.url)
        return now.bytes > 0
    }
}
