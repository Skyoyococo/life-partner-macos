import CryptoKit
import Foundation

/// One request per connection, only exact static paths and one binary endpoint.
/// Explicit Host + Origin, no CORS, forwarding, chunked bodies, file URLs or query strings.
public struct PhoneHTTP: Sendable {
    public static let routes: Set<String> = ["/", "/pad.css", "/pad.js", "/cipher.js"]
    public static let bodyLimit = 6 * 1024 * 1024 + 64
    public enum Result: Sendable, Equatable {
        case more, invalid
        case get(String)
        case post(Data)
    }
    private var headerLength = 0
    private var bodyLength = 0
    private var buffer = Data()
    public init() {}
    public mutating func receive(_ chunk: Data, authority: String, large: Bool) -> Result {
        guard !chunk.isEmpty, buffer.count + chunk.count <= 8192 + (large ? Self.bodyLimit : 65536) else {
            return .invalid
        }
        buffer.append(chunk)
        if headerLength == 0 {
            guard let border = buffer.range(of: Data([13, 10, 13, 10])) else {
                return buffer.count > 8192 ? .invalid : .more
            }
            headerLength = border.upperBound
            guard headerLength <= 8192,
                let header = String(data: buffer.prefix(border.lowerBound), encoding: .ascii)
            else { return .invalid }
            let lines = header.components(separatedBy: "\r\n")
            let first = lines[0].components(separatedBy: " ")
            guard first.count == 3, first[2] == "HTTP/1.1" else { return .invalid }
            var fields = [String: String]()
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":"), line.first != " ", line.first != "\t" else {
                    return .invalid
                }
                let key = line[..<colon].lowercased()
                guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), fields[key] == nil
                else { return .invalid }
                fields[key] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
            guard fields["host"] == authority, fields["transfer-encoding"] == nil,
                fields["content-encoding"] == nil, fields["expect"] == nil
            else { return .invalid }
            if first[0] == "GET" {
                guard Self.routes.contains(first[1]), headerLength == buffer.count,
                    (fields["content-length"] ?? "0") == "0"
                else { return .invalid }
                return .get(first[1])
            }
            guard first[0] == "POST", first[1] == "/v1", fields["x-life-partner"] == "2",
                fields["content-type"] == "application/octet-stream",
                fields["origin"] == "http://" + authority, let text = fields["content-length"],
                text.utf8.allSatisfy({ (48...57).contains($0) }),
                let length = Int(text), (29...(large ? Self.bodyLimit : 65536)).contains(length)
            else { return .invalid }
            bodyLength = length
        }
        if buffer.count < headerLength + bodyLength { return .more }
        guard buffer.count == headerLength + bodyLength else { return .invalid }
        return .post(Data(buffer.suffix(bodyLength)))
    }
}

public enum PhoneAccess: String, CaseIterable, Sendable, Codable, Identifiable {
    case media, player, buttons, reading, adaptive, duty, replay, pointer, records, clipboard, watch, screenshot,
        region,
        files, actions
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .media: "媒体与上下翻页"
        case .player: "锁定播放目标"
        case .buttons: "按钮搬家"
        case .reading: "自动阅读"
        case .adaptive: "随应用换键"
        case .duty: "小青值班动态"
        case .replay: "字幕回看"
        case .pointer: "触控板和单击"
        case .records: "今日记录与记账"
        case .clipboard: "双向剪贴板"
        case .watch: "监测进度"
        case .screenshot: "主屏截图"
        case .region: "实时选区"
        case .files: "照片与文件"
        case .actions: "运行组合"
        }
    }
    public var help: String {
        switch self {
        case .media: "播放、暂停、音量、滚动。需要辅助功能。"
        case .player: "可在已支持的播放器中选择本次播放目标。播放仍需媒体授权。"
        case .buttons: "仅允许按下你在 Mac 选定的前台播放器控件。需辅助功能。"
        case .reading: "只在 Mac 选定的浏览器启动、调速和停止自动滚动。"
        case .adaptive: "只发送应用类别。允许专用按键和本机阅读标记，需辅助功能。"
        case .replay: "在手机点「读取最近字幕」时，发送本机最近 30 句原文和译文。"
        case .duty: "仅任务状态，允许静默与定位。无法批准操作或读取对话。"
        case .pointer: "移动指针、点击前台内容。需要辅助功能。"
        case .records: "手机能看今日合计和可选烟包，也可直接新增记录。"
        case .clipboard: "手机能主动取回或写入当前纯文本，不同步历史。"
        case .watch: "只显示监测数量与状态，不发送监测文字和画面。"
        case .screenshot: "每次都需在 Mac 确认，才能把主屏截图发给手机。"
        case .region: "手机只看你在 Mac 框选的内容。切换页面时注意隐私。"
        case .files: "手机可发照片到背包，只能下载你指定的单个文件。"
        case .actions: "只有在组合编辑器中也授权给手机的动作可以运行。"
        }
    }
}

public struct PhoneInstruction: Codable, Sendable {
    public enum Command: String, Codable, Sendable {
        case hello, state, disconnect, media, move, tap, scroll, record, readClip, writeClip, requestShot, shot,
            view, download, routine, adaptive, duty, replay, player, reading, button
        public var permission: PhoneAccess? {
            switch self {
            case .hello, .state, .disconnect: nil
            case .media, .scroll: .media
            case .player: .player
            case .button: .buttons
            case .reading: .reading
            case .adaptive: .adaptive
            case .duty: .duty
            case .replay: .replay
            case .move, .tap: .pointer
            case .record: .records
            case .readClip, .writeClip: .clipboard
            case .requestShot, .shot: .screenshot
            case .view: .region
            case .download: .files
            case .routine: .actions
            }
        }
    }
    public let command: Command
    public let value: String?
    public let option: String?
    public let x: Double?
    public let y: Double?
    public let choice: Int?
    public init(
        _ command: Command, value: String? = nil, option: String? = nil, x: Double? = nil, y: Double? = nil,
        choice: Int? = nil
    ) {
        self.command = command
        self.value = value
        self.option = option
        self.x = x
        self.y = y
        self.choice = choice
    }
    public var pinnedID: UUID? {
        guard command == .button, let value, value.utf8.count == 36, option == nil, x == nil, y == nil,
            choice == nil
        else { return nil }
        return UUID(uuidString: value)
    }
    public func record(packs: PackList, now: Date = Date()) throws -> Entry {
        guard command == .record, let choice, let kind = Kind(rawValue: choice) else {
            throw LedgerError("记录类型不可用")
        }
        switch kind {
        case .expense:
            guard let cents = Money.parse(value ?? "") else { throw LedgerError("请输入有效金额") }
            let category = option ?? "其他"
            guard !category.isEmpty, category.count <= 12,
                category.rangeOfCharacter(from: .controlCharacters) == nil
            else { throw LedgerError("请检查分类") }
            return Entry(kind: kind, date: now, cents: cents, category: category)
        case .smoking:
            if let option, !option.isEmpty {
                guard let pack = packs.items.first(where: { $0.label == option }) else {
                    throw LedgerError("烟包设置变化，请刷新")
                }
                return Entry(kind: kind, date: now, pack: pack)
            }
            return Entry(kind: kind, date: now, pack: packs.selected)
        default: return Entry(kind: kind, date: now)
        }
    }
}

public enum PhonePayload: Sendable {
    case command(PhoneInstruction)
    case photo(Data)
    public var permission: PhoneAccess? {
        switch self {
        case .command(let item): item.command.permission
        case .photo: .files
        }
    }
    private static func json(_ data: Data) -> PhoneInstruction? {
        guard data.count <= 65536 else { return nil }
        return try? JSONDecoder().decode(PhoneInstruction.self, from: data)
    }
    public init?(_ data: Data) {
        guard let first = data.first else { return nil }
        if first == 1, data.count > 1, data.count <= 6 * 1024 * 1024 + 1 {
            self = .photo(Data(data.dropFirst()))
        } else if first == 0, let item = Self.json(Data(data.dropFirst())) {
            self = .command(item)
        } else {
            return nil
        }
    }
}

/// Each QR has a new 256-bit key. The first valid, user-confirmed device owns
/// the session. Nonces use an 8-byte random client prefix, an increasing 31-bit
/// sequence, and a direction bit. A response can be sealed once per accepted request.
public struct PhoneGate: Sendable {
    public enum Phase: Sendable, Equatable {
        case new
        case pending(String)
        case linked, closed
    }
    public private(set) var phase: Phase = .new
    public private(set) var remote = ""
    public let created: Double
    private var lastUse: Double
    private var prefix = Data()
    private var high: UInt32 = 0
    private var outstanding = Set<Data>()
    private let key: SymmetricKey
    public static let purpose = Data("LifePartner.local.v2".utf8)
    public init(now: Double = ProcessInfo.processInfo.systemUptime) {
        created = now
        lastUse = now
        key = SymmetricKey(size: .bits256)
    }
    public var fragment: String {
        key.withUnsafeBytes { Data($0).base64EncodedString() }.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public func valid(at now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard now >= created, phase != .closed else { return false }
        if phase != .linked { return now - created < 180 }
        return now - created < 7200 && now - lastUse < 600
    }
    public mutating func confirm(at now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard valid(at: now), case .pending = phase else { return false }
        phase = .linked
        lastUse = now
        return true
    }
    public mutating func close() {
        phase = .closed
        outstanding.removeAll()
    }
    public mutating func accept(_ body: Data, from ip: String, now: Double = ProcessInfo.processInfo.systemUptime)
        -> (Data, PhonePayload)?
    {
        guard valid(at: now), body.count >= 29, body.count <= PhoneHTTP.bodyLimit, !ip.isEmpty,
            remote.isEmpty || remote == ip, outstanding.count < 12
        else { return nil }
        let nonce = Data(body.prefix(12))
        let client = Data(nonce.prefix(8))
        let n = UInt32(bigEndian: nonce.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard n > high, n < 0x8000_0000, prefix.isEmpty || prefix == client,
            let box = try? ChaChaPoly.SealedBox(combined: body),
            let plain = try? ChaChaPoly.open(box, using: key, authenticating: Self.purpose),
            let payload = PhonePayload(plain)
        else { return nil }
        switch phase {
        case .new:
            guard case .command(let item) = payload, item.command == .hello, let code = item.value,
                code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) })
            else { return nil }
            remote = ip
            prefix = client
            phase = .pending(code)
        case .pending:
            guard case .command(let item) = payload, [.state, .disconnect].contains(item.command) else {
                return nil
            }
        case .linked:
            if case .command(let item) = payload {
                guard item.command != .hello else { return nil }
                if ![.state, .shot].contains(item.command) { lastUse = now }
            } else {
                lastUse = now
            }
        case .closed: return nil
        }
        high = n
        outstanding.insert(nonce)
        return (nonce, payload)
    }
    public mutating func discard(_ nonce: Data) { outstanding.remove(nonce) }
    public mutating func seal(_ payload: Data, for request: Data) -> Data? {
        guard phase != .closed, outstanding.remove(request) != nil else { return nil }
        var nonce = request
        nonce[8] |= 0x80
        guard let iv = try? ChaChaPoly.Nonce(data: nonce) else { return nil }
        return try? ChaChaPoly.seal(payload, using: key, nonce: iv, authenticating: Self.purpose).combined
    }
}
