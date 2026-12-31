import CryptoKit
import Foundation
import Testing

@testable import BuddyCore

@Test func onlyPhoneOrigin() {
    let host = "192.168.8.10:4000"
    let message =
        "POST /v1 HTTP/1.1\r\nHost: \(host)\r\nOrigin: http://\(host)\r\nX-Life-Partner: 2\r\nContent-Type: application/octet-stream\r\nContent-Length: 60\r\n\r\n"
    let body = Data(repeating: 1, count: 60)
    var p = PhoneHTTP()
    let bytes = Data(message.utf8) + body
    for c in bytes.dropLast() {
        #expect(p.receive(Data([c]), authority: host, large: false) == .more)
    }
    #expect(p.receive(Data([1]), authority: host, large: false) == .post(body))
    for wrong in [
        message.replacingOccurrences(of: "Origin: http://" + host, with: "Origin: null"),
        message.replacingOccurrences(of: "Content-Length:", with: "Content-Length: 60\r\nContent-Length:"),
        message.replacingOccurrences(of: "Host:", with: "Transfer-Encoding: chunked\r\nHost:"),
        message.replacingOccurrences(of: "Host: " + host, with: "Host: mydomain"),
        message.replacingOccurrences(of: "/v1", with: "/v1?key=1"),
        message.replacingOccurrences(of: "Length: 60", with: "Length: 84000000"),
        "GET /../abc HTTP/1.1\r\nHost: \(host)\r\n\r\n",
    ] {
        var q = PhoneHTTP()
        #expect(q.receive(Data(wrong.utf8) + body, authority: host, large: true) == .invalid)
    }
    var q = PhoneHTTP()
    #expect(
        q.receive(Data("GET / HTTP/1.1\r\nHost: \(host)\r\n\r\n".utf8), authority: host, large: false) == .get("/")
    )
}
@Test func onlyConfirmedPhoneCanControl() throws {
    var gate = PhoneGate(now: 100)
    let key = SymmetricKey(
        data: Data(
            base64Encoded: gate.fragment.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
                of: "_", with: "/") + "=")!)
    let peer = "192.168.1.9"
    func packet(_ c: PhoneInstruction.Command, n: UInt8, prefix: UInt8 = 9) throws -> Data {
        let iv = try ChaChaPoly.Nonce(data: Data(repeating: prefix, count: 8) + Data([0, 0, 0, n]))
        let msg = try JSONEncoder().encode(PhoneInstruction(c, value: "512834"))
        return try ChaChaPoly.seal(Data([0]) + msg, using: key, nonce: iv, authenticating: PhoneGate.purpose)
            .combined
    }
    let hello = try packet(.hello, n: 1)
    let next = try packet(.media, n: 2)
    #expect(gate.accept(next, from: peer, now: 102) == nil)
    #expect(gate.accept(hello, from: peer, now: 101) != nil)
    #expect(gate.phase == .pending("512834"))
    #expect(gate.accept(hello, from: peer, now: 101) == nil)
    #expect(gate.accept(next, from: peer, now: 101) == nil)
    let didConfirm = gate.confirm(at: 102)
    #expect(didConfirm)
    #expect(gate.accept(next, from: "192.168.1.8", now: 104) == nil)
    let other = try packet(.media, n: 2, prefix: 4)
    #expect(gate.accept(other, from: peer, now: 105) == nil)
    var altered = next
    altered[16] ^= 1
    #expect(gate.accept(altered, from: peer, now: 105) == nil)
    let result = gate.accept(next, from: peer, now: 106)
    let nonce = try #require(result?.0)
    #expect(result?.1.permission == .media)
    let body = Data([0, 7])
    let response = gate.seal(body, for: nonce)
    let encrypted = try #require(response)
    let decoded = try ChaChaPoly.open(
        ChaChaPoly.SealedBox(combined: encrypted), using: key, authenticating: PhoneGate.purpose)
    #expect(decoded == body && encrypted[8] == 128)
    #expect(gate.seal(body, for: nonce) == nil)
    #expect(gate.accept(encrypted, from: peer, now: 106) == nil)
    #expect(gate.accept(next, from: peer, now: 106) == nil)
    #expect(gate.valid(at: 705) && !gate.valid(at: 706))
    gate.close()
    #expect(!gate.valid(at: 107))
    #expect(!PhoneGate(now: 1).valid(at: 181))
}
@Test func phoneLogValidation() throws {
    let price = try SmokePack(brand: "样例", price: 2250, sticks: 20)
    let packs = PackList(items: [price], selected: price)
    let e = try PhoneInstruction(.record, value: "19.35", choice: 3).record(packs: packs)
    #expect(e.cents == 1935 && e.category == "其他")
    #expect(try PhoneInstruction(.record, choice: 4).record(packs: packs).pack == price)
    #expect(throws: LedgerError.self) {
        try PhoneInstruction(.record, value: "-7", choice: 3).record(packs: packs)
    }
    #expect(throws: LedgerError.self) {
        try PhoneInstruction(.record, option: "替换", choice: 4).record(packs: packs)
    }
    #expect(throws: LedgerError.self) { try PhoneInstruction(.record, choice: 15).record(packs: packs) }
    #expect(
        IPv4Address.isLocal("192.168.0.4") && !IPv4Address.isLocal("8.8.8.8") && !IPv4Address.isLocal("127.0.0.1"))
}
