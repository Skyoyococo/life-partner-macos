import Darwin
import Foundation

public enum DevTool: String, CaseIterable, Identifiable, Sendable {
    case json = "JSON 格式化"
    case clock = "时间戳"
    case base64 = "Base64"
    case url = "URL 编解码"
    case uuid = "UUID 生成"
    case naming = "命名转换"
    case diff = "文本对比"
    case regex = "正则测试"
    case ports = "端口占用"
    case network = "本机 IP"
    case color = "颜色转换"
    public var id: String { "dev." + String(describing: self) }
    public var icon: String {
        switch self {
        case .json: "curlybraces"
        case .clock: "clock"
        case .base64: "number.square"
        case .url: "link"
        case .uuid: "number"
        case .naming: "character.cursor.ibeam"
        case .diff: "rectangle.split.2x1"
        case .regex: "asterisk"
        case .ports: "network"
        case .network: "wifi"
        case .color: "paintpalette"
        }
    }
    public var example: String {
        switch self {
        case .json: #"{"name":"小青","tools":["划词翻译","截图"],"awake":true}"#
        case .clock: "1735689600"
        case .base64: "Life Partner"
        case .url: "小青 & Life Partner"
        case .uuid: "1"
        case .naming: "myHTTPServer_status"
        case .diff: "Life Partner\n1.7.2"
        case .regex: "Life Partner 2.0.0"
        case .ports: "8080"
        case .network: ""
        case .color: "#227759"
        }
    }

    public static func prettyJSON(_ input: String, compact: Bool = false) throws -> String {
        let obj = try JSONSerialization.jsonObject(with: Data(input.utf8), options: .fragmentsAllowed)
        var opts: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        if !compact { opts.insert(.prettyPrinted) }
        let data = try JSONSerialization.data(withJSONObject: obj, options: opts)
        return String(decoding: data, as: UTF8.self)
    }

    public static func date(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Double(s), number.isFinite {
            let secs = abs(number) > 100_000_000_000 ? number / 1000 : number
            guard (-62_135_596_800...253_402_300_799).contains(secs) else { return nil }
            return Date(timeIntervalSince1970: secs)
        }
        for format in ["yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = format
            f.isLenient = false
            if let date = f.date(from: s) { return date }
        }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: s) { return date }
        iso.formatOptions.insert(.withFractionalSeconds)
        return iso.date(from: s)
    }
    public static func local(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f.string(from: date)
    }

    public static func naming(_ input: String) -> [String] {
        let words =
            input
            .replacingOccurrences(of: "([A-Z]+)([A-Z][a-z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.lowercased() }
        let caps = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return [
            (words.first ?? "") + caps.dropFirst().joined(), caps.joined(), words.joined(separator: "_"),
            words.joined(separator: "-"), words.joined(separator: "_").uppercased(), input.lowercased(),
            input.uppercased(),
        ]
    }
    public static let nameStyles = ["camelCase", "PascalCase", "snake_case", "kebab-case", "常量名", "小写", "大写"]

    public static func diff(_ original: String, _ edited: String) throws -> String {
        func lines(_ text: String) -> [Substring] {
            text.replacingOccurrences(of: "\r\n", with: "\n").split(
                separator: "\n", omittingEmptySubsequences: false)
        }
        let a = lines(original)
        let b = lines(edited)
        guard a.count + b.count <= 3000 else { throw DevError("两份文本合计请控制在 3,000 行内。") }
        let changes = b.difference(from: a)
        var removed = Set<Int>()
        var added = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let i, _, _): added.insert(i)
            }
        }
        var i = 0
        var j = 0
        var result = [String]()
        while i < a.count || j < b.count {
            if removed.contains(i) {
                result.append("− " + a[i])
                i += 1
            } else if added.contains(j) {
                result.append("+ " + b[j])
                j += 1
            } else {
                result.append("  " + a[i])
                i += 1
                j += 1
            }
        }
        return result.joined(separator: "\n")
    }

    public static func regexMatches(pattern: String, text: String) throws -> String {
        guard !pattern.isEmpty, pattern.utf8.count <= 4096, text.utf8.count <= 262144 else {
            throw DevError("请输入正则表达式（≤4 KiB）和测试文本（≤256 KiB）。")
        }
        let expression = try NSRegularExpression(pattern: pattern)
        var lines = [String]()
        expression.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            guard let match else { return }
            let ranges = (0..<min(match.numberOfRanges, 24)).compactMap { (i: Int) -> String? in
                guard let r = Range(match.range(at: i), in: text) else { return nil }
                return (i == 0 ? "" : "$\(i) ") + text[r].prefix(200)
            }
            lines.append(
                "\(lines.count+1)  [\(match.range.location), \(match.range.length)]  \(ranges.joined(separator:"  ·  "))"
            )
            if lines.count == 200 { stop.pointee = true }
        }
        return lines.isEmpty ? "没有匹配项" : lines.joined(separator: "\n") + (lines.count == 200 ? "\n仅显示前 200 项" : "")
    }

    public func convert(_ input: String, extra: String = "", mode: Int = 0) throws -> String {
        guard input.utf8.count <= 1_048_576, extra.utf8.count <= 1_048_576 else {
            throw DevError("输入请控制在 1 MiB 内。")
        }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .json: return try Self.prettyJSON(input, compact: mode == 1)
        case .clock:
            guard let date = Self.date(value) else { throw DevError("请输入秒、毫秒、本地日期时间或 ISO 8601 时间。") }
            return
                "本地时间   \(Self.local(date))\nUTC       \(ISO8601DateFormatter().string(from:date))\n秒         \(Int64(floor(date.timeIntervalSince1970)))\n毫秒       \(Int64((date.timeIntervalSince1970 * 1000).rounded()))"
        case .base64:
            if mode == 0 { return Data(input.utf8).base64EncodedString() }
            guard let data = Data(base64Encoded: value.filter { !$0.isWhitespace }),
                let plain = String(data: data, encoding: .utf8)
            else { throw DevError("无法解码为 UTF-8 文本。") }
            return plain
        case .url:
            if mode == 1 {
                guard let plain = input.removingPercentEncoding else { throw DevError("无效的百分号编码。") }
                return plain
            }
            return input.addingPercentEncoding(
                withAllowedCharacters: CharacterSet(
                    charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
        case .uuid:
            guard let count = Int(value), (1...100).contains(count) else { throw DevError("数量应在 1 到 100 之间。") }
            return (0..<count).map { _ in UUID().uuidString.lowercased() }.joined(separator: "\n")
        case .naming: return Self.naming(input)[Self.nameStyles.indices.contains(mode) ? mode : 0]
        case .diff: return try Self.diff(input, extra)
        case .regex: return try Self.regexMatches(pattern: extra, text: input)
        case .network:
            let interfaces = IPv4Address.current()
            return interfaces.isEmpty
                ? "没有可用的局域网地址" : interfaces.map { "\($0.name)    \($0.address)" }.joined(separator: "\n")
        case .ports: throw DevError("请在本机查询端口。")
        case .color:
            guard let c = PixelColor(value) else { throw DevError("请输入 #RGB、#RRGGBB、#RRGGBBAA、RGB 或 RGBA 颜色。") }
            return "\(c.hex)\n\(c.rgb)\n\(c.rgba)"
        }
    }
}

public struct DevError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct PixelColor: Equatable, Sendable {
    public let r, g, b, a: Int
    public init(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int = 255) {
        (r, g, b, a) = (red, green, blue, alpha)
    }
    public init?(_ raw: String) {
        let str = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hex = str.hasPrefix("#") ? String(str.dropFirst()) : str
        if [3, 4, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) {
            let s = hex.count <= 4 ? hex.map { String(repeating: String($0), count: 2) }.joined() : hex
            guard let num = UInt32(s + (s.count == 6 ? "ff" : ""), radix: 16) else { return nil }
            self.init(Int(num >> 24), Int(num >> 16 & 255), Int(num >> 8 & 255), Int(num & 255))
        } else {
            var digits = str
            if str.hasPrefix("rgb(") || str.hasPrefix("rgba(") {
                guard str.hasSuffix(")"), let start = str.firstIndex(of: "(") else { return nil }
                digits = String(str[str.index(after: start)..<str.index(before: str.endIndex)])
            }
            let parts = digits.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard (3...4).contains(parts.count), let r = Int(parts[0]), let g = Int(parts[1]),
                let b = Int(parts[2]),
                [r, g, b].allSatisfy({ (0...255).contains($0) }),
                let a = Double(parts.count == 4 ? parts[3] : "1"), (0...1).contains(a)
            else { return nil }
            self.init(r, g, b, Int((a * 255).rounded()))
        }
    }
    public var hex: String {
        String(format: "#%02X%02X%02X", r, g, b) + (a == 255 ? "" : String(format: "%02X", a))
    }
    public var rgb: String { "rgb(\(r), \(g), \(b))" }
    public var rgba: String { "rgba(\(r), \(g), \(b), \(String(format:"%.3f",Double(a)/255)))" }
}

public struct IPv4Address: Sendable, Hashable {
    public let name: String
    public let address: String
    public let mask: UInt32
    public var privateLAN: Bool { Self.isLocal(address) }
    public static func isLocal(_ address: String) -> Bool {
        var out = in_addr()
        guard inet_pton(AF_INET, address, &out) == 1 else { return false }
        let ip = UInt32(bigEndian: out.s_addr)
        return ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8
    }
    public func contains(_ remote: String) -> Bool {
        guard mask != 0, Self.isLocal(remote) else { return false }
        return (inet_addr(remote) & mask) == (inet_addr(address) & mask)
    }
    public static func current() -> [Self] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result = [Self]()
        var cur = list
        while let item = cur?.pointee {
            cur = item.ifa_next
            guard item.ifa_flags & UInt32(IFF_UP) != 0, item.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                let addr = item.ifa_addr, addr.pointee.sa_family == AF_INET, let mask = item.ifa_netmask
            else { continue }
            let ip = UnsafeRawPointer(addr).assumingMemoryBound(to: sockaddr_in.self)
            let m = UnsafeRawPointer(mask).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr
            guard let s = inet_ntoa(ip.pointee.sin_addr) else { continue }
            result.append(Self(name: String(cString: item.ifa_name), address: String(cString: s), mask: m))
        }
        return result.sorted { $0.name < $1.name }
    }
}

public enum ClipSuggestion: Equatable, Sendable {
    case translate, qr
    case dev(DevTool)
    public static func detect(_ value: String) -> Self {
        let s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.first == "{" || s.first == "[", (try? JSONSerialization.jsonObject(with: Data(s.utf8))) != nil {
            return .dev(.json)
        }
        if [10, 13].contains(s.count), s.utf8.allSatisfy({ (48...57).contains($0) }) { return .dev(.clock) }
        if s.hasPrefix("#") || s.lowercased().hasPrefix("rgb"), PixelColor(s) != nil { return .dev(.color) }
        if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") { return .qr }
        if s.contains("%"), let decoded = s.removingPercentEncoding, decoded != s { return .dev(.url) }
        return .translate
    }
}
