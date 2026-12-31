import Darwin
import Foundation

/// Read-only lookups by vnode for a file or a whole mount. For a directory, examine the current
/// user's open descriptors once, not the contents of every subdirectory on disk.
public struct FileUser: Identifiable, Equatable, Sendable {
    public let id: pid_t
    public let name: String
    private let start: UInt64

    public init?(_ pid: pid_t) {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else {
            return nil
        }
        self.id = pid
        self.start = info.pbi_start_tvsec &* 1_000_000 &+ info.pbi_start_tvusec
        name = withUnsafeBytes(of: &info.pbi_name) { buffer in
            let bytes = buffer.prefix(while: { $0 != 0 })
            return bytes.isEmpty ? "进程 \(pid)" : String(decoding: bytes, as: UTF8.self)
        }
    }
    public var current: Bool { Self(id) == self }
}

public struct FileUseResult: Sendable {
    public enum Scope: String, Sendable {
        case file = "文件"
        case folder = "文件夹"
        case volume = "磁盘"
    }
    public let url: URL
    public let scope: Scope?
    public let users: [FileUser]
    public let warning: String?
}

public enum FileUseProbe {
    public static let limit = 8
    private static let maxPids = 8192
    private struct FolderPrefix {
        let path: String
        let bytes: [UInt8]
        let ascii: Int
        init(_ original: String) {
            path = original + "/"
            bytes = Array(path.utf8)
            ascii = bytes.prefix(while: { $0 < 128 }).count
        }
        func contains(_ entry: inout vnode_info_path) -> Bool {
            withUnsafeBytes(of: &entry.vip_path) { buffer in
                // Almost all paths can be discarded before allocating any String.
                guard ascii <= buffer.count, buffer.prefix(ascii).elementsEqual(bytes.prefix(ascii)) else {
                    return false
                }
                if ascii == bytes.count || buffer.starts(with: bytes) { return true }
                // The kernel and Finder can use different Unicode normalization for the same name.
                return String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self).hasPrefix(path)
            }
        }
    }

    /// Avoid walking the filesystem, or retaining paths unrelated to the request.
    private static func descendants(
        _ directory: URL, until deadline: ContinuousClock.Instant, pids: inout Set<pid_t>
    ) -> Bool {
        // Foundation can shorten /private/var to /var. The kernel reports the physical path.
        guard let buffer = directory.withUnsafeFileSystemRepresentation({ realpath($0, nil) }) else {
            return false
        }
        let prefix = FolderPrefix(String(cString: buffer))
        free(buffer)
        var other = [pid_t](repeating: 0, count: maxPids)
        let count = other.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_UID_ONLY), getuid(), $0.baseAddress, Int32($0.count))
        }
        guard count >= 0 else { return false }
        var complete = Int(count) < other.count * MemoryLayout<pid_t>.stride
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: 4096)
        var opened = vnode_fdinfowithpath()
        var cwd = proc_vnodepathinfo()
        let cwdSize = Int32(MemoryLayout.size(ofValue: cwd))
        let openedSize = Int32(MemoryLayout.size(ofValue: opened))
        for pid in other.prefix(Int(count) / MemoryLayout<pid_t>.stride) where pid > 0 && !pids.contains(pid) {
            if Task.isCancelled || ContinuousClock.now >= deadline { return false }
            if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &cwd, cwdSize) == cwdSize
                && prefix.contains(&cwd.pvi_cdir)
            {
                pids.insert(pid)
                continue
            }
            let bytes = list.withUnsafeMutableBytes {
                proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
            }
            guard bytes > 0 else { continue }
            let n = Int(bytes) / MemoryLayout<proc_fdinfo>.stride
            if n >= list.count { complete = false }
            for file in list.prefix(n) where file.proc_fdtype == PROX_FDTYPE_VNODE {
                if Task.isCancelled || ContinuousClock.now >= deadline { return false }
                if proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &opened, openedSize) == openedSize,
                    prefix.contains(&opened.pvip)
                {
                    pids.insert(pid)
                    break
                }
            }
        }
        return complete
    }

    public static func search(_ url: URL, until deadline: ContinuousClock.Instant = .now + .seconds(4))
        -> FileUseResult
    {
        func fail(_ reason: String) -> FileUseResult {
            FileUseResult(url: url, scope: nil, users: [], warning: reason)
        }
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
            return fail("请选择访达中的本机路径。")
        }
        if Task.isCancelled || ContinuousClock.now >= deadline { return fail("查询已停止，请减少选择后重试。") }
        let real = url.standardizedFileURL.resolvingSymlinksInPath()
        var initial = stat()
        guard stat(real.path, &initial) == 0,
            let values = try? real.resourceValues(forKeys: [.isDirectoryKey, .isVolumeKey, .volumeURLKey])
        else {
            return fail("路径不存在或无法访问，请重新选择。")
        }
        let scope: FileUseResult.Scope =
            values.isVolume == true || values.volume?.standardizedFileURL.path == real.path
            ? .volume : values.isDirectory == true ? .folder : .file
        var storage = [pid_t](repeating: 0, count: maxPids)
        let flags: UInt32 = scope == .volume ? UInt32(PROC_LISTPIDSPATH_PATH_IS_VOLUME) : 0
        let bytes = storage.withUnsafeMutableBytes { buf in
            real.withUnsafeFileSystemRepresentation { ptr -> Int32 in
                guard let ptr else { return -1 }
                return proc_listpidspath(
                    UInt32(PROC_UID_ONLY), getuid(), ptr, flags, buf.baseAddress, Int32(buf.count))
            }
        }
        guard bytes >= 0 else { return fail("系统未能完成查询，请检查路径和权限。") }
        var pids = Set(storage.prefix(Int(bytes) / MemoryLayout<pid_t>.stride).filter { $0 > 0 })
        var complete = Int(bytes) < storage.count * MemoryLayout<pid_t>.stride
        if scope == .folder, !descendants(real, until: deadline, pids: &pids) { complete = false }
        let users = pids.sorted().prefix(160).compactMap(FileUser.init).sorted { a, b in
            a.name == b.name ? a.id < b.id : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        var last = stat()
        guard stat(url.path, &last) == 0, last.st_dev == initial.st_dev, last.st_ino == initial.st_ino else {
            return fail("查询期间文件或路径已变化，请重新检查。")
        }
        let warning = !complete || pids.count > 160 ? "只显示部分结果，请缩小范围后查询。" : nil
        return FileUseResult(url: url, scope: scope, users: users, warning: warning)
    }
}
