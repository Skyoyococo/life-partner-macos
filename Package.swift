// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Some Command Line Tools builds omit this subdirectory when discovering Swift Testing macros.
// Only the test target needs this fallback. Xcode resolves its own plugins.
let tools = "/Library/Developer/CommandLineTools"
let testing = tools + "/usr/lib/swift/host/plugins/testing"
let testSettings: [SwiftSetting] =
    (Context.environment["DEVELOPER_DIR"] ?? tools) == tools
    && FileManager.default.fileExists(atPath: testing + "/libTestingMacros.dylib")
    ? [.unsafeFlags(["-plugin-path", testing])] : []

let package = Package(
    name: "Life Partner",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "BuddyCore"),
        .executableTarget(name: "LifePartner", dependencies: ["BuddyCore"]),
        .testTarget(name: "BuddyCoreTests", dependencies: ["BuddyCore"], swiftSettings: testSettings)
    ]
)
