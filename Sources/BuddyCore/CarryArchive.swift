import Foundation

public struct CarryManifest: Codable, Equatable, Sendable {
    public struct Part: Codable, Identifiable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case file = "文件引用"
            case link = "链接"
            case text = "背包文字"
            case image = "背包图片"
            case clip = "剪贴板文字"
            case pin = "静态贴图"
            case shot = "截图"
            case watch = "监测条件"
            case pending = "未完任务"
            case timer = "定时草稿"
            public var image: Bool { self == .pin || self == .shot || self == .image }
        }
        public let id: UUID
        public let kind: Kind
        public let label: String
        public let bytes: Int
        init(kind: Kind, label: String, bytes: Int) {
            id = UUID()
            self.kind = kind
            self.label = String(label.prefix(90))
            self.bytes = bytes
        }
    }
    public let created: Date
    public let expires: Date
    public let parts: [Part]
    public var valid: Bool {
        guard expires > created, expires.timeIntervalSince(created) <= 86_401,
            (1...32).contains(parts.count), Set(parts.map(\.id)).count == parts.count,
            parts.allSatisfy({ $0.label.count <= 90 && (1...CarryArchive.maxPart).contains($0.bytes) })
        else { return false }
        return parts.reduce(0, { $0 + $1.bytes }) <= CarryArchive.limit
    }
}

/// Only UUID-named blobs within the private staging folder. Publish the index
/// last so a failed replacement cannot destroy the previous selection.
public struct CarryArchive: Sendable {
    public static let limit = 16 * 1_048_576
    public static let maxPart = 6 * 1_048_576
    public typealias Part = CarryManifest.Part
    public let folder: URL
    private var index: URL { folder.appendingPathComponent("carry-v1.json") }
    private var fm: FileManager { .default }
    public init(root: URL) { folder = root.appendingPathComponent("Carry-v1", isDirectory: true) }
    private func blob(_ key: UUID) -> URL { folder.appendingPathComponent(key.uuidString + ".carry") }
    private func checkedFolder(create: Bool = false) throws -> Bool {
        if !fm.fileExists(atPath: folder.path) {
            if !create { return false }
            try fm.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let attributes = try folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard attributes.isSymbolicLink != true, attributes.isDirectory == true else {
            throw CocoaError(.fileReadNoPermission)
        }
        return true
    }
    private func data(_ url: URL, limit: Int) throws -> Data {
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard attributes.isSymbolicLink != true, attributes.isRegularFile == true, let size = attributes.fileSize,
            (1...limit).contains(size)
        else { throw CocoaError(.fileReadCorruptFile) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), data.count == size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }
    private func put(_ data: Data, _ url: URL) throws {
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    public func inspect(now: Date = Date()) throws -> CarryManifest? {
        guard try checkedFolder() else { return nil }
        guard fm.fileExists(atPath: index.path) else {
            try sweep(keeping: [])
            return nil
        }
        guard let manifest = try? JSONDecoder().decode(CarryManifest.self, from: data(index, limit: 128 * 1024)),
            manifest.valid
        else { throw LedgerError("行李索引损坏，无法取回。可手动清空。") }
        if manifest.expires <= now || manifest.created.timeIntervalSince(now) > 300 {
            try clear()
            return nil
        }
        try sweep(keeping: Set(manifest.parts.map(\.id)))
        return manifest
    }
    public func payload(_ part: Part, now: Date = Date()) throws -> Data {
        guard let valid = try inspect(now: now), valid.parts.contains(part) else {
            throw LedgerError("行李已过期或被替换。")
        }
        let d = try data(blob(part.id), limit: part.bytes)
        guard d.count == part.bytes else { throw LedgerError("单项内容不完整。") }
        return d
    }
    public func clear() throws {
        guard try checkedFolder() else { return }
        try sweep(keeping: [])
        if fm.fileExists(atPath: index.path) { try fm.removeItem(at: index) }
    }
    private func sweep(keeping: Set<UUID>) throws {
        for url in try fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        where url.pathExtension == "carry" {
            let name = url.deletingPathExtension().lastPathComponent
            guard let uuid = UUID(uuidString: name), uuid.uuidString == name, !keeping.contains(uuid) else {
                continue
            }
            let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if attrs.isRegularFile == true || attrs.isSymbolicLink == true { try fm.removeItem(at: url) }
        }
    }
    public func pack(
        _ selections: [(Part.Kind, String)], hours: Int, now: Date = Date(), load: (Int) throws -> Data
    ) throws -> CarryManifest {
        guard (1...32).contains(selections.count), [1, 4, 12, 24].contains(hours) else {
            throw LedgerError("请勾选 1 到 32 项，并选择保留时长。")
        }
        _ = try checkedFolder(create: true)
        var parts = [Part]()
        var keep = false
        defer { if !keep { for part in parts { try? fm.removeItem(at: blob(part.id)) } } }
        var remaining = Self.limit
        for (i, pick) in selections.enumerated() {
            let raw = try load(i)
            guard (1...Self.maxPart).contains(raw.count), raw.count <= remaining else {
                throw LedgerError("单项不能超过 6 MiB，总计不能超过 16 MiB。请减少勾选项。")
            }
            remaining -= raw.count
            let part = Part(kind: pick.0, label: pick.1, bytes: raw.count)
            parts.append(part)
            try put(raw, blob(part.id))
        }
        let manifest = CarryManifest(
            created: now, expires: now.addingTimeInterval(Double(hours) * 3600), parts: parts)
        guard manifest.valid else { throw LedgerError("行李不可用。") }
        try put(try JSONEncoder().encode(manifest), index)
        keep = true
        try sweep(keeping: Set(parts.map(\.id)))
        return manifest
    }
}
