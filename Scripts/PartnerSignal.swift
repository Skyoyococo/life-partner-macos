import Darwin
import Foundation

/// Tiny, fail-open hook helper. Only a separately configured Claude status line has display output.
@main struct PartnerSignal {
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 2 else { return }
        let quota = args[1] == "quota"
        let agent = DutyAgent(rawValue: args[1])
        guard quota || (agent != nil && agent != .demo) else { return }
        let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(
            "Library/Application Support/WKbuddy/" + (quota ? ClaudeLimits.pipeName : DutyPulse.pipeName))
        let fd = open(file.path, O_WRONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var attr = stat()
        guard fstat(fd, &attr) == 0, attr.st_uid == getuid(), (attr.st_mode & S_IFMT) == S_IFIFO,
            attr.st_mode & 0o077 == 0
        else { return }
        signal(SIGPIPE, SIG_IGN)
        func emit<T: PartnerFrame>(_ value: T) {
            guard value.valid, var bytes = try? JSONEncoder().encode(value), bytes.count < 500 else { return }
            bytes.append(10)
            _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        }
        if agent == .build {
            guard args.count == 4, let status = DutyPhase(rawValue: args[3]) else { return }
            emit(DutyPulse(agent: .build, session: args[2], phase: status))
            return
        }
        var input = Data()
        do {
            while let chunk = try FileHandle.standardInput.read(upToCount: 16384), !chunk.isEmpty {
                guard input.count + chunk.count <= 2_097_152 else { return }
                input.append(chunk)
            }
        } catch { return }
        if quota {
            guard let data = ClaudeLimits.status(input) else { return }
            emit(data)
            print(data.display)
        } else if let agent, let parsed = DutyPulse.hook(input, agent: agent) {
            emit(parsed)
        }
    }
}
