import Darwin
import Foundation

/// Short-lived stdio client. Only initialize and the read-only rate-limits method are sent.
/// The installed Codex CLI owns authentication. No login files, session logs or web cookies are read.
public enum CodexQuota {
    public enum Issue: LocalizedError {
        case missing, unavailable, timeout, invalid
        public var errorDescription: String? {
            switch self {
            case .missing: "没有找到 Codex。请安装或在设置中指定 codex 可执行文件。"
            case .unavailable: "Codex 无法读取额度。请确认命令行已登录支持额度查询的 ChatGPT 账户。"
            case .timeout: "Codex 查询超时，请检查网络后再试。"
            case .invalid: "未收到有效额度。请检查 Codex 版本和登录状态。"
            }
        }
    }
    public static func executable(override: String = "") -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let names = ["ChatGPT", "Codex"].flatMap { app in
            ["/Applications", home + "/Applications"].flatMap { root in
                let prefix = root + "/" + app + ".app/Contents/Resources/"
                return [
                    prefix + "codex-cli/CodexCLI.app/Contents/MacOS/codex", prefix + "codex",
                    prefix + "codex-cli/bin/codex",
                ]
            }
        }
        let choices =
            override.isEmpty
            ? names + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex"] : [override]
        return choices.lazy.filter { path in
            guard path.hasPrefix("/"), path.hasSuffix("/codex"), FileManager.default.isExecutableFile(atPath: path)
            else { return false }
            let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            return (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.first.map { URL(fileURLWithPath: $0) }
    }

    public static func read(executable: URL, timeout: TimeInterval = 15) throws -> [QuotaReading] {
        try Task.checkCancellation()
        let child = Process()
        let input = Pipe()
        let output = Pipe()
        child.executableURL = executable
        child.arguments = ["app-server", "--listen", "stdio://"]
        child.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { throw Issue.missing }
        let writer = input.fileHandleForWriting
        let fd = output.fileHandleForReading.fileDescriptor
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer {
            try? writer.close()
            try? output.fileHandleForReading.close()
            // Closing stdin normally ends the app server. Bound cleanup if a CLI stops responding.
            for _ in 0..<20 where child.isRunning { usleep(10000) }
            if child.isRunning { child.terminate() }
            for _ in 0..<25 where child.isRunning { usleep(10000) }
            if child.isRunning { _ = Darwin.kill(child.processIdentifier, SIGKILL) }
        }
        func send(_ json: String) throws {
            do { try writer.write(contentsOf: Data((json + "\n").utf8)) } catch { throw Issue.unavailable }
        }
        try send(
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"life_partner","title":"Life Partner","version":"4.1.0"}}}"#
        )
        var started = false
        var bytes = Data()
        var block = [UInt8](repeating: 0, count: 8192)
        let end = ContinuousClock.now + .seconds(timeout)
        var budget = 1_048_576
        while ContinuousClock.now < end {
            try Task.checkCancellation()
            var request = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&request, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw Issue.unavailable }
            let count = Darwin.read(fd, &block, block.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw Issue.unavailable }
            budget -= count
            guard budget >= 0 else { throw Issue.invalid }
            bytes.append(contentsOf: block.prefix(count))
            while let endOfLine = bytes.firstIndex(of: 10) {
                let line = Data(bytes[..<endOfLine])
                bytes.removeSubrange(...endOfLine)
                guard let envelope = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                    let id = envelope["id"] as? Int, envelope["method"] == nil
                else { continue }
                if id == 1 && !started {
                    guard envelope["result"] != nil else { throw Issue.invalid }
                    started = true
                    try send(#"{"method":"initialized"}"#)
                    try send(#"{"id":2,"method":"account/rateLimits/read"}"#)
                } else if id == 2 && started {
                    guard let value = envelope["result"] as? [String: Any] else { throw Issue.unavailable }
                    let payload = try JSONSerialization.data(withJSONObject: value)
                    let readings = QuotaReading.codex(payload)
                    guard !readings.isEmpty else { throw Issue.invalid }
                    return readings
                }
            }
            guard bytes.count < 524288 else { throw Issue.invalid }
        }
        throw Issue.timeout
    }
}
