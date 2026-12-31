import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PetManifest: Codable, Equatable, Sendable {
    public struct Cycle: Codable, Equatable, Sendable {
        public let seconds: Int
        public let fromY: Int
        public let toY: Int
        public let overlay: [Int]
        public let rotation: Double?

        public func progress(elapsed: TimeInterval, seconds override: Int? = nil) -> Double {
            let duration = Double(override ?? seconds)
            let time = max(0, elapsed).truncatingRemainder(dividingBy: duration)
            return min(1, time / (duration - min(1, duration * 0.04)))
        }
    }
    public let version: Int
    public let name: String
    public let frameWidth: Int
    public let frameHeight: Int
    public let fps: Int
    public let states: [String: [Int]]
    public let greetings: [String]?
    public let cycle: Cycle?

    public func validate(width: Int, height: Int) throws {
        guard version == 1 else { throw PetError("请使用版本 1 的桌宠格式。") }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 24,
            (greetings ?? []).count <= 16,
            ([name] + (greetings ?? [])).allSatisfy({
                !$0.isEmpty && $0.count <= 48 && $0.rangeOfCharacter(from: .controlCharacters) == nil
            })
        else { throw PetError("名称为 1–24 个字，问候语最多 16 条，每条 1–48 个字。") }
        guard (1...4096).contains(width), (1...4096).contains(height), width * height <= 4_194_304,
            (1...width).contains(frameWidth), (1...height).contains(frameHeight),
            width % frameWidth == 0, height % frameHeight == 0,
            width / frameWidth * (height / frameHeight) <= 128
        else { throw PetError("图片必须能整齐切分为 1–128 帧，请检查 frameWidth 和 frameHeight。") }
        let total = width / frameWidth * (height / frameHeight)
        func valid(_ frames: [Int]) -> Bool {
            (1...256).contains(frames.count) && frames.allSatisfy { (0..<total).contains($0) }
        }
        guard (1...15).contains(fps), states["idle"] != nil,
            states.keys.allSatisfy({
                ["idle", "tap", "drag", "remind", "receive", "carry", "sleep", "wake", "point"].contains($0)
            }),
            states.values.allSatisfy(valid)
        else { throw PetError("需要 idle 动作，帧编号应从 0 开始且小于 \(total)，帧率为 1–15。") }
        if let cycle {
            guard (5...86400).contains(cycle.seconds), (0..<frameHeight).contains(cycle.fromY),
                cycle.toY > cycle.fromY, cycle.toY <= frameHeight,
                valid(cycle.overlay), abs(cycle.rotation ?? 0) <= 45
            else { throw PetError("请检查循环时间、裁剪范围、叠加帧和旋转角度。") }
        }
    }
}

public struct PetError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Import only two bounded, local files. Nothing in a manifest specifies a file path or command.
public struct PetPack {
    public let manifest: PetManifest
    public let bitmap: CGImage
    private let data: Data

    private static func read(_ file: URL, limit: Int) throws -> Data {
        guard file.isFileURL,
            (try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
                $0.isRegularFile == true && $0.isSymbolicLink != true
            }) == true
        else { throw PetError("找不到普通文件 \(file.lastPathComponent)，请检查角色包。") }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: limit + 1), bytes.count <= limit else {
            throw PetError("\(file.lastPathComponent) 为空或过大。")
        }
        return bytes
    }
    public static func metadata(in folder: URL) throws -> PetManifest {
        let json = try read(folder.appendingPathComponent("pet.json"), limit: 32768)
        do { return try JSONDecoder().decode(PetManifest.self, from: json) } catch {
            throw PetError("pet.json 格式错误，请对照示例检查版本、名称、尺寸、帧率和动作。")
        }
    }
    public init(url: URL) throws {
        let single = url.pathExtension.lowercased() == "png" && !url.hasDirectoryPath
        let folder = url.lastPathComponent == "pet.json" ? url.deletingLastPathComponent() : url
        let png = try Self.read(single ? url : folder.appendingPathComponent("pet.png"), limit: 8_388_608)
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
            CGImageSourceGetType(source) as String? == UTType.png.identifier, CGImageSourceGetCount(source) == 1,
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = props[kCGImagePropertyPixelWidth] as? Int,
            let height = props[kCGImagePropertyPixelHeight] as? Int
        else { throw PetError("需要有效的静态 PNG 图片。") }
        let info: PetManifest
        if single {
            info = PetManifest(
                version: 1, name: String(url.deletingPathExtension().lastPathComponent.prefix(24)),
                frameWidth: width, frameHeight: height, fps: 1, states: ["idle": [0]], greetings: nil, cycle: nil)
        } else {
            info = try Self.metadata(in: folder)
        }
        try info.validate(width: width, height: height)
        guard
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            image.width == width, image.height == height,
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw PetError("无法读取完整的 PNG 数据。") }
        bitmap = image
        data = png
        manifest = info
    }

    @discardableResult public func install(in library: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let staging = library.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        try data.write(to: staging.appendingPathComponent("pet.png"))
        try JSONEncoder().encode(manifest).write(to: staging.appendingPathComponent("pet.json"))
        let destination = library.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.moveItem(at: staging, to: destination)
        return destination
    }
}
