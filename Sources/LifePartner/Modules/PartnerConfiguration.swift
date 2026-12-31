import AppKit
import BuddyCore

/// Share confirmation, conflict detection and backups between task hooks and the opt-in status line.
@MainActor enum PartnerConfiguration {
    private static func file(for agent: DutyAgent) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let env = ProcessInfo.processInfo.environment
        if agent == .codex {
            if let path = env["CODEX_HOME"], path.hasPrefix("/") {
                return URL(fileURLWithPath: path).appendingPathComponent("hooks.json")
            }
            return home.appendingPathComponent(".codex/hooks.json")
        }
        if let path = env["CLAUDE_CONFIG_DIR"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path).appendingPathComponent("settings.json")
        }
        return home.appendingPathComponent(".claude/settings.json")
    }

    static func update(
        agent: DutyAgent, install: Bool, copy: Bool, board: NSPasteboard, statusLine: Bool,
        merge: (Data?) throws -> Data
    ) throws -> String? {
        if copy {
            copyText(String(decoding: try merge(nil), as: UTF8.self), to: board)
            return statusLine ? "已复制状态栏配置片段。请先检查已有的 statusLine 设置。" : "已复制独立配置片段，请手动合并 hooks 字段。"
        }
        let url = file(for: agent)
        let fm = FileManager.default
        func current() throws -> Data? {
            if !fm.fileExists(atPath: url.path) { return nil }
            let val = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard val.isSymbolicLink == false, val.isRegularFile == true, (val.fileSize ?? Int.max) < 2_097_152
            else { throw DutyHooks.Issue.unexpected }
            return try Data(contentsOf: url)
        }
        let before = try current()
        if !install && before == nil { return statusLine ? nil : "没有需要移除的配置。" }
        let merged = try merge(before)
        if let before, let old = try JSONSerialization.jsonObject(with: before) as? NSDictionary,
            let new = try JSONSerialization.jsonObject(with: merged) as? NSDictionary, old == new
        {
            // The receiver may have been turned off independently since the last installation.
            if statusLine { return nil }
            return "配置已经是需要的状态。"
        }
        let alert = NSAlert()
        let part = statusLine ? "额度状态栏" : "本地事件"
        alert.messageText = (install ? "接入" : "移除") + agent.title + " 的" + part + "？"
        let detail =
            statusLine ? "只转发额度百分比与重置时间。请在 Claude Code 开启新会话，收到回复后查看。" : "辅助程序只转发状态，不会替你授权。请在客户端复核钩子并开启新会话。"
        alert.informativeText =
            "将" + (install ? "合并" : "移除") + " Life Partner 的" + part + "，已有文件会在原目录备份。" + detail + "\n\n" + url.path
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: install ? "合并配置" : "移除配置")
        guard alert.runModal() == .alertSecondButtonReturn else { return "未修改配置。" }
        try fm.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard try current() == before else { throw DutyHooks.Issue.unexpected }
        if let before {
            let backup = url.appendingPathExtension("life-partner-" + UUID().uuidString + ".bak")
            try before.write(to: backup, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        try merged.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return nil
    }
}
