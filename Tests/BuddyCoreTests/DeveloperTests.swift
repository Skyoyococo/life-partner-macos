import Foundation
import Testing

@testable import BuddyCore

@Test func conversions() throws {
    #expect(try DevTool.base64.convert("5bCP6Z2S", mode: 1) == "小青")
    #expect(try DevTool.url.convert("a + &/") == "a%20%2B%20%26%2F")
    #expect(try DevTool.url.convert("%2B", mode: 1) == "+")
    #expect(try DevTool.naming.convert("MyHTTPServer foo") == "myHttpServerFoo")
    #expect(try DevTool.naming.convert("helloWorld", mode: 2) == "hello_world")
    #expect(DevTool.date("1234567890") == DevTool.date("1234567890000"))
    #expect(DevTool.date("nan") == nil)
    #expect(try DevTool.json.convert(" {\"abc\": 1 } ", mode: 1) == "{\"abc\":1}")
    #expect(try DevTool.diff.convert("one\ntwo", extra: "one\nthree") == "  one\n− two\n+ three")
    #expect(try DevTool.diff.convert("a\nb\n", extra: "a\nb\nc\n") == "  a\n  b\n+ c\n  ")
    #expect(
        try DevTool.uuid.convert("5").split(separator: "\n").compactMap { UUID(uuidString: String($0)) }.count == 5
    )
    #expect(try DevTool.regex.convert("abc 123", extra: "([0-9]+)").contains("$1 123"))
    #expect(throws: Error.self) { try DevTool.regex.convert("x", extra: "[") }
    #expect(throws: Error.self) { try DevTool.json.convert("[ invalid") }
    #expect(throws: Error.self) { try DevTool.uuid.convert("900") }
    #expect(PixelColor("rgba(170, 187, 204, 1)") == PixelColor("#abc"))
    #expect(PixelColor("#ABC8")?.hex == "#AABBCC88")
    #expect(PixelColor("rgba(256,256,256,0)") == nil)
    #expect(ClipSuggestion.detect("[1,2]") == (.dev(.json)))
    #expect(ClipSuggestion.detect("1234567890") == (.dev(.clock)))
    #expect(ClipSuggestion.detect("apple") == (.translate))
    #expect(ClipSuggestion.detect("https://example.com") == (.qr))
    #expect(IPv4Address.isLocal("172.16.4.3") && !IPv4Address.isLocal("172.32.0.1"))
}
