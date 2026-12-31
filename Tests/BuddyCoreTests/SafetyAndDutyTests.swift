import BuddyCore
import Foundation
import Testing

@Test func muteOnlyOnRouteLossOrExplicitWake() {
    var s = OutputSafety()
    #expect(s.update(.speakers) == .unchanged)
    #expect(s.update(.wireless) == .unchanged)
    #expect(s.update(nil) == .unchanged)
    #expect(s.update(.wired) == .unchanged)
    #expect(s.update(.speakers) == .protect)
    #expect(s.update(.speakers) == .unchanged)
    #expect(s.update(.wireless) == .reconnected)
    #expect(s.update(.wireless, wake: true) == .unchanged)
    s.reset(.speakers)
    #expect(s.update(.speakers, wake: true) == .protect)
    s.reset(.usb)
    #expect(s.update(.speakers) == .unchanged)
    s.watchUSB = true
    s.reset(.usb)
    #expect(s.update(.speakers) == .protect)
}

@Test func hooksDropContentAndBoundSessions() throws {
    let id = UUID()
    let input = try JSONSerialization.data(withJSONObject: [
        "session_id": id.uuidString, "hook_event_name": "PermissionRequest", "tool_input": "private body",
        "cwd": "/private",
    ])
    let pulse = try #require(DutyPulse.hook(input, agent: .codex))
    #expect(pulse.phase == .waiting)
    let out = try JSONEncoder().encode(pulse)
    #expect(!String(decoding: out, as: UTF8.self).contains("private"))
    var stream = DutyFrames()
    #expect(stream.feed(Data(repeating: 65, count: 1024)).isEmpty)
    #expect(stream.feed(Data([10]) + out.prefix(16)).isEmpty)
    #expect(stream.feed(out.dropFirst(16) + Data([10])) == [pulse])
    var b = DutyBoard()
    #expect(b.receive(pulse) == true)
    #expect(b.receive(pulse) == false)
    #expect(b.receive(.init(agent: .claude, session: "/tmp/x", phase: .complete)) == false)
    for i in 1...100 { b.receive(.init(agent: .build, session: String(i), phase: .complete)) }
    #expect(b.items.count == DutyBoard.capacity && b.waiting.count == 1)
    #expect(b.receive(.init(agent: .codex, session: pulse.session, phase: .ended)) == true)
    #expect(b.waiting.isEmpty)
}

@Test func agentTaskIDsAndInterruption() throws {
    let input = Data(#"{"session_id":"thr_A123","hook_event_name":"Interrupt"}"#.utf8)
    let interrupted = try #require(DutyPulse.hook(input, agent: .codex))
    #expect(interrupted.phase == .ended && interrupted.session == "thr_A123")
    let failure = Data(
        #"{"session_id":"abc123","hook_event_name":"StopFailure","error_details":"do not relay"}"#.utf8)
    #expect(DutyPulse.hook(failure, agent: .claude)?.phase == .failed)
    for bad in ["a string", "a;b", String(repeating: "x", count: 71), "a/b", ""] {
        #expect(!DutyPulse(agent: .codex, session: bad, phase: .working).valid)
    }
    let child = Data(#"{"session_id":"a","hook_event_name":"Stop","agent_id":"subagent"}"#.utf8)
    #expect(DutyPulse.hook(child, agent: .codex) == nil)
}

@Test func mergeOnlyOwnAgentHooks() throws {
    let original = Data(
        #"{"theme":"blue","hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}]}}"#.utf8)
    for client in [DutyAgent.claude, .codex] {
        func merge(_ data: Data, _ add: Bool) throws -> Data {
            try DutyHooks.merge(
                existing: data, agent: client, helper: "/A B/o'k/PartnerSignal", pipe: "/a+b", install: add)
        }
        let first = try merge(original, true)
        let twice = try merge(first, true)
        #expect(first == twice)
        let final = try merge(twice, false)
        let fm = try JSONSerialization.jsonObject(with: final) as? NSDictionary
        let om = try JSONSerialization.jsonObject(with: original) as? NSDictionary
        #expect(fm == om)
        #expect(throws: (any Error).self) { try merge(Data(#"{"hooks":["bad"]}"#.utf8), true) }
    }
}

@Test func notifierCannotMaskBuildFailures() throws {
    for (cmd, result) in [("/usr/bin/true", Int32(0)), ("(exit 42)", Int32(42))] {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        let script = DutyHooks.buildExample(helper: "/usr/bin/false")
            .replacingOccurrences(of: "swift build", with: cmd)
        child.arguments = ["-ec", script]
        try child.run()
        child.waitUntilExit()
        #expect(child.terminationStatus == result)
    }
}
