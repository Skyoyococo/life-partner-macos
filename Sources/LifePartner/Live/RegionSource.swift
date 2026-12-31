import AppKit
@preconcurrency import ScreenCaptureKit
import VideoToolbox

/// The screenshot uses the visible display. A live task prefers a single unobstructed source window.
/// Never switch to the underlying desktop if a bound window disappears.
@MainActor final class RegionSource {
    let size: CGSize
    let name: String
    let followsWindow: Bool
    private let filter: SCContentFilter
    private let displayRect: CGRect?
    private let extent: CGSize
    private let scale: CGFloat
    nonisolated let crop: CGRect
    let windowID: CGWindowID?
    let ownerPID: pid_t?

    init(filter: SCContentFilter, area: CGRect, window: SCWindow?) {
        self.filter = filter
        self.size = area.size
        scale = max(1, CGFloat(filter.pointPixelScale))
        followsWindow = window != nil
        windowID = window?.windowID
        ownerPID = window?.owningApplication?.processID
        if let window {
            name = window.owningApplication?.applicationName ?? "原窗口"
            displayRect = nil
            extent = window.frame.size
            crop = CGRect(
                x: area.minX / extent.width, y: area.minY / extent.height,
                width: area.width / extent.width, height: area.height / extent.height)
        } else {
            name = "可见屏幕区域"
            displayRect = area
            extent = area.size
            crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
    }

    static func resolve(id: CGDirectDisplayID, rect: CGRect, screenshot: Bool) async throws -> (
        RegionSource, CGImage?
    ) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let global = rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
        let ordered =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let candidates = content.windows.filter {
            $0.windowLayer == 0 && $0.isOnScreen && $0.frame.intersects(global)
        }
        let top = ordered.lazy.compactMap { item -> SCWindow? in
            guard let id = item[kCGWindowNumber as String] as? CGWindowID else { return nil }
            return candidates.first { $0.windowID == id }
        }.first
        let source: RegionSource
        if let top, top.frame.contains(global), top.owningApplication?.processID != getpid() {
            let local = global.offsetBy(dx: -top.frame.minX, dy: -top.frame.minY)
            source = RegionSource(filter: SCContentFilter(desktopIndependentWindow: top), area: local, window: top)
        } else {
            let excluded = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
            source = RegionSource(filter: filter, area: rect, window: nil)
        }
        guard screenshot else { return (source, nil) }
        let visible = RegionSource(
            filter: SCContentFilter(display: display, excludingWindows: []), area: rect, window: nil)
        return (source, try await visible.snapshot(fullResolution: true))
    }

    private func configuration(fps: Int, fullResolution: Bool = false) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        if let displayRect { config.sourceRect = displayRect }
        // On a single-window stream crop after rendering. A number of macOS versions ignore sourceRect there.
        let ratio = fullResolution ? scale : min(scale, 2560 / max(extent.width, extent.height))
        config.width = max(2, Int((extent.width * ratio).rounded()))
        config.height = max(2, Int((extent.height * ratio).rounded()))
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.showsCursor = false
        config.capturesAudio = false
        config.queueDepth = 3
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(fps))
        return config
    }

    nonisolated static func cropped(_ image: CGImage, unit: CGRect) -> CGImage? {
        if unit == CGRect(x: 0, y: 0, width: 1, height: 1) { return image }
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let rect = CGRect(x: unit.minX * w, y: unit.minY * h, width: unit.width * w, height: unit.height * h)
        return image.cropping(to: rect.integral)
    }
    func snapshot(fullResolution: Bool = false) async throws -> CGImage {
        #if DEBUG
            if let windowID, let drawing = SmokeFrames.fixtures[windowID] {
                guard let frame = Self.cropped(drawing(), unit: crop) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return frame
            }
        #endif
        let config = configuration(fps: 1, fullResolution: fullResolution)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let frame = Self.cropped(image, unit: crop) else { throw CocoaError(.fileReadCorruptFile) }
        return frame
    }
    func stream(fps: Int, output: FrameOutput) throws -> SCStream {
        let stream = SCStream(filter: filter, configuration: configuration(fps: fps), delegate: output)
        try stream.addStreamOutput(
            output, type: .screen,
            sampleHandlerQueue: DispatchQueue(label: "LifePartner.live.frames", qos: .userInitiated))
        return stream
    }
}

/// A single waiting frame is sufficient, even while the user is moving or resizing the panel.
final class FrameOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private let crop: CGRect
    let frames: AsyncThrowingStream<CGImage, Error>
    private let send: AsyncThrowingStream<CGImage, Error>.Continuation
    init(_ crop: CGRect) {
        self.crop = crop
        (frames, send) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { send.finish(throwing: error) }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid, let pixel = buffer.imageBuffer,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue
        else { return }
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pixel, options: nil, imageOut: &image) == noErr,
            let image, let region = RegionSource.cropped(image, unit: crop)
        else { return }
        send.yield(region)
    }
}
