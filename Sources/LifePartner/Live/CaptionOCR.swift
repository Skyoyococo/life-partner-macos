import Foundation
import ImageIO
import UniformTypeIdentifiers

// One isolated Vision worker per active subtitle stream. Keep its model warm while
// reading, and close both pipes when the user pauses or closes the floating panel.
actor CaptionOCR {
    private let worker = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var started = false
    private static func read(_ file: FileHandle, _ size: Int) throws -> Data {
        var data = Data()
        while data.count < size {
            guard let chunk = try file.read(upToCount: size - data.count), !chunk.isEmpty else {
                throw CocoaError(.fileReadUnknown)
            }
            data.append(chunk)
        }
        return data
    }
    private static func receive(_ file: FileHandle, limit: Int) throws -> Data {
        let size = Int(try read(file, 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
        guard size > 0, size <= limit else { throw CocoaError(.fileReadCorruptFile) }
        return try read(file, size)
    }
    private static func send(_ data: Data, _ file: FileHandle) throws {
        var size = UInt32(data.count).littleEndian
        try file.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) })
        try file.write(contentsOf: data)
    }
    static func runWorker() throws {
        while let data = try? receive(.standardInput, limit: 32 * 1024 * 1024) {
            try autoreleasepool {
                guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                    let img = CGImageSourceCreateImageAtIndex(src, 0, nil)
                else { throw CocoaError(.fileReadCorruptFile) }
                let reading = try ShotScanner.recognize(.text, image: img)
                try send(JSONEncoder().encode(reading.lines), .standardOutput)
            }
        }
    }
    func text(_ image: CGImage) async throws -> String {
        try Task.checkCancellation()
        if !started {
            worker.executableURL = Bundle.main.executableURL
            worker.arguments = ["--caption-ocr"]
            worker.standardInput = input
            worker.standardOutput = output
            try worker.run()
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            started = true
        }
        return try await withTaskCancellationHandler {
            try autoreleasepool {
                try Task.checkCancellation()
                let data = NSMutableData()
                guard
                    let writer = CGImageDestinationCreateWithData(data, UTType.tiff.identifier as CFString, 1, nil)
                else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(writer, image, nil)
                guard CGImageDestinationFinalize(writer), data.length <= 32 * 1024 * 1024 else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try Self.send(Data(referencing: data), input.fileHandleForWriting)
                let result = try Self.receive(output.fileHandleForReading, limit: 1024 * 1024)
                let lines = try JSONDecoder().decode([String].self, from: result)
                try Task.checkCancellation()
                return String(
                    lines.prefix(6).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(
                        480))
            }
        } onCancel: { [worker] in
            if worker.isRunning { worker.terminate() }
        }
    }
    func close() {
        guard started else { return }
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if worker.isRunning { worker.terminate() }
        worker.waitUntilExit()
    }
}
