import AppKit

if CommandLine.arguments.contains("--verify-preview") && Bundle.main.bundleIdentifier != "local.wkbuddy.preview43" {
    exit(64)
}
if CommandLine.arguments == [CommandLine.arguments[0], "--caption-ocr"] {
    do { try CaptionOCR.runWorker() } catch { exit(1) }
} else if CommandLine.arguments == [CommandLine.arguments[0], "--test-regex"] {
    do { try LocalProcess.regexWorker() } catch { exit(1) }
} else if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--read-shot" {
    guard let action = ShotAction(rawValue: CommandLine.arguments[2]) else { exit(1) }
    do { try ShotScanner.runWorker(action) } catch { exit(1) }
} else if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--make-icon" {
    try Artwork.exportIcon(to: CommandLine.arguments[2])
} else if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--widget-artwork" {
    try Artwork.exportWidgetArt(to: CommandLine.arguments[2])
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
