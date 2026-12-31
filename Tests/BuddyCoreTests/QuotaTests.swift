import BuddyCore
import Foundation
import Testing

private let startOfSample = Date(timeIntervalSince1970: 1_800_000_000)
private func sample(_ use: Int, _ time: Int64 = 1_800_000_200, at date: Date = startOfSample) -> QuotaReading {
    let raw = #"{"rateLimits":{"primary":{"usedPercent":\#(use),"windowDurationMins":300,"resetsAt":\#(time)}}}"#
    return QuotaReading.codex(Data(raw.utf8), now: date)[0]
}
@Test func codexBucketsIgnoreUnknownUsage() {
    let raw =
        #"{"rateLimits":{"primary":{"usedPercent":88}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":73,"windowDurationMins":300,"resetsAt":1800000200},"secondary":null},"extra":{"primary":{"usedPercent":null},"secondary":{"usedPercent":107,"windowDurationMins":10080}}}}"#
    let list = QuotaReading.codex(Data(raw.utf8), now: startOfSample)
    #expect(list.map(\.left) == [27, 0])
    #expect(list.first?.period == "5 小时")
    #expect(list.last?.period == "7 天")
    #expect(list.first?.reset?.timeIntervalSince1970 == 1_800_000_200)
    #expect(QuotaReading.codex(Data(#"{"rateLimits":{"primary":{"usedPercent":null}}}"#.utf8)).isEmpty)
    #expect(QuotaReading.codex(Data("invalid".utf8)).isEmpty)
    #expect(sample(80).left == 20)
}
@Test func claudeStatusOnlySendsLimits() throws {
    let raw =
        #"{"prompt":"SECRET","session_id":"SECRET","rate_limits":{"five_hour":{"used_percentage":91.5,"resets_at":1800000200},"seven_day":{"used_percentage":43,"resets_at":1800000400}}}"#
    let status = try #require(ClaudeLimits.status(Data(raw.utf8)))
    var encoded = try JSONEncoder().encode(status)
    #expect(!String(decoding: encoded, as: UTF8.self).contains("SECRET"))
    let windows = QuotaReading.claude(status, now: startOfSample)
    #expect(windows.map(\.left) == [8.5, 57])
    #expect(windows[0].service == .claude)
    #expect(ClaudeLimits.status(Data(#"{"rate_limits":{}}"#.utf8)) == nil)
    #expect(ClaudeLimits.status(Data(#"{"rate_limits":{"five_hour":{"used_percentage":-1}}}"#.utf8)) == nil)
    encoded.append(10)
    var frames = PartnerFrames<ClaudeLimits>()
    #expect(frames.feed(encoded.prefix(10)).isEmpty)
    #expect(frames.feed(encoded.dropFirst(10)) == [status])
    #expect(frames.feed(Data(repeating: 1, count: 620) + encoded + encoded) == [status])
}
@Test func quotaStateTransitionsAreConfirmed() {
    var watch = QuotaWatch()
    #expect(watch.update(sample(91), threshold: 10) == .low)
    #expect(watch.update(sample(99), threshold: 10) == nil)
    #expect(watch.update(sample(0, 1_799_999_999), threshold: 10) == nil)
    #expect(watch.update(sample(10, 1_800_100_000), threshold: 10) == .restored)
    #expect(watch.update(sample(10), threshold: 10) == nil)
    #expect(
        QuotaWatch.nextCheck(now: startOfSample, minutes: 30, readings: [sample(80)]).timeIntervalSince(
            startOfSample) == 208)
    #expect(
        QuotaWatch.nextCheck(now: startOfSample, minutes: 30, readings: [sample(80, 1_700_000_000)])
            .timeIntervalSince(startOfSample) == 1800)
}
@Test func dailyUsageSeparatesWindowsAndDays() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var days = [QuotaDay]()
    for value in [sample(36), sample(46), sample(46), sample(8, 1_800_001_000)] {
        days = QuotaDay.include([value], in: days, now: startOfSample, calendar: calendar)
    }
    #expect(days.count == 1)
    #expect(days.first?.observed == 10)
    #expect(days.first?.low == 54)
    for day in 1...35 {
        let next = startOfSample.addingTimeInterval(Double(day * 86400))
        days = QuotaDay.include([sample(3, 1_900_000_000, at: next)], in: days, now: next, calendar: calendar)
    }
    #expect(days.count == 30)
    #expect(days.allSatisfy { $0.observed == 0 })
}
@Test func statusLineDoesNotOverwriteOtherTools() throws {
    func merge(_ original: Data, install: Bool = true) throws -> Data {
        try ClaudeLimits.merge(
            existing: original, helper: "/temp/A' B/PartnerSignal", pipe: "/temp/test's", install: install)
    }
    let data = Data(#"{"hooks":{"Stop":[]},"mode":"test"}"#.utf8)
    let modified = try merge(data)
    #expect(try merge(modified) == modified)
    let reverted = try merge(modified, install: false)
    #expect(
        try (JSONSerialization.jsonObject(with: reverted) as? NSDictionary)
            == (JSONSerialization.jsonObject(with: data) as? NSDictionary))
    let custom = Data(#"{"statusLine":{"type":"command","command":"existing"}}"#.utf8)
    #expect(throws: ClaudeLimits.Conflict.self) { try merge(custom) }
    #expect(throws: ClaudeLimits.Conflict.self) { try merge(custom, install: false) }
}
@Test func codexOptionalLiveRead() throws {
    guard ProcessInfo.processInfo.environment["LP_TEST_QUOTA_LIVE"] == "1" else { return }
    let path = try #require(CodexQuota.executable())
    let result = try CodexQuota.read(executable: path)
    #expect(!result.isEmpty)
    #expect(result.allSatisfy { $0.service == .codex && (0...100).contains($0.left) })
    print("PASS Codex app-server · real account response with percentages (values omitted)")
}

@Test func missingQuotaDoesNotInventFullAllowance() {
    let data =
        #"{"rateLimits":{"primary":{"usedPercent":55}},"rateLimitsByLimitId":{"codex":null,"extra":{"primary":{"usedPercent":-1},"secondary":{"usedPercent":50}}}}"#
    let rows = QuotaReading.codex(Data(data.utf8))
    #expect(rows.map(\.left) == [45, 50])
    #expect(rows.map(\.bucket) == ["codex", "extra"])
    #expect(QuotaReading.codex(Data(#"{"rateLimits":{"primary":{"usedPercent":-1}}}"#.utf8)).isEmpty)
    #expect(
        QuotaReading.codex(
            Data(#"{"rateLimits":{"primary":{"usedPercent":"?"},"secondary":{"usedPercent":10}}}"#.utf8)
        ).map(\.left) == [90])
    let alt =
        #"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":80}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":4}}}}"#
    #expect(QuotaReading.codex(Data(alt.utf8)).map(\.left) == [96])
}

@Test func cliErrorsAreBoundedAndPrivate() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let url = root.appendingPathComponent("codex")
    func fixture(_ lines: String) throws {
        try Data(("#!/bin/sh\n" + lines + "\n").utf8).write(to: url)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
    #expect(CodexQuota.executable(override: url.path) == nil)
    try fixture(
        """
        read -r init
        echo '{"id":1,"error":{"message":"PRIVATE"}}'
        """)
    #expect(CodexQuota.executable(override: url.path)?.path == url.path)
    do {
        _ = try CodexQuota.read(executable: url, timeout: 1)
        Issue.record("unexpected success")
    } catch { #expect(!error.localizedDescription.contains("PRIVATE")) }
    try fixture(
        """
        read -r init
        echo '{"id":1,"result":{}}'
        read -r ok
        read -r request
        echo '{"id":2,"error":{"message":"PRIVATE"}}'
        """)
    #expect(throws: CodexQuota.Issue.self) { try CodexQuota.read(executable: url, timeout: 1) }
    let pidFile = root.appendingPathComponent("mock.pid")
    try fixture(
        """
        echo $$ > "\(pidFile.path)"
        exec /bin/sleep 20
        """)
    func fixtureStopped() throws -> Bool {
        let raw = try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = pid_t(raw), pid > 0 else { return false }
        return kill(pid, 0) != 0 && errno == ESRCH
    }
    let start = ContinuousClock.now
    do {
        _ = try CodexQuota.read(executable: url, timeout: 0.25)
        Issue.record("missed timeout")
    } catch CodexQuota.Issue.timeout {}
    #expect(ContinuousClock.now - start < .seconds(4))
    #expect(try fixtureStopped())
    try fm.removeItem(at: pidFile)
    let worker = Task.detached { try CodexQuota.read(executable: url) }
    for _ in 0..<120 where !fm.fileExists(atPath: pidFile.path) { try await Task.sleep(for: .milliseconds(10)) }
    worker.cancel()
    let cancelled = await worker.result
    if case .failure(let error) = cancelled {
        #expect(error is CancellationError)
    } else {
        Issue.record("expected cancellation")
    }
    #expect(try fixtureStopped())
}
