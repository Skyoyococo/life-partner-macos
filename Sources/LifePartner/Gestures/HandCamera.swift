import AVFoundation
import BuddyCore
import VideoToolbox
import Vision

/// A single camera engine for gestures and opt-in phone scanning. No frame
/// crosses the queue in gesture mode. Preview mode permits one in-flight frame.
final class HandCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Update: Sendable {
        case ready
        case frame(HandSample?, TimeInterval)
        case failed(String)
    }
    private let receive: @MainActor @Sendable (Update) -> Void
    private let queue = DispatchQueue(label: "local.wkbuddy.hand-camera", qos: .userInitiated)
    private let preview: (@MainActor @Sendable (CGImage) -> Void)?
    private var presenting = false
    private var session: AVCaptureSession?
    private var request: VNDetectHumanHandPoseRequest?
    private var lastTime = -Double.infinity
    private var errorCount = 0

    init(
        preview: (@MainActor @Sendable (CGImage) -> Void)? = nil,
        receive: @escaping @MainActor @Sendable (Update) -> Void
    ) {
        self.preview = preview
        self.receive = receive
    }
    private func send(_ update: Update) {
        DispatchQueue.main.async { [receive] in receive(update) }
    }

    func start() { queue.async { self.configure() } }

    func stop() {
        queue.async {
            NotificationCenter.default.removeObserver(self)
            self.session?.stopRunning()
            self.session = nil
            self.request = nil
        }
    }

    private func configure() {
        // Never silently switch to Continuity Camera, a virtual device, or an external webcam.
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
        else {
            send(.failed("找不到 Mac 内置摄像头，请确认屏幕已打开。"))
            return
        }
        let session = AVCaptureSession()
        let output = AVCaptureVideoDataOutput()
        guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
            send(.failed("无法使用内置摄像头，请检查权限或稍后再试。"))
            return
        }
        session.addInput(input)
        if preview != nil && session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            send(.failed("摄像头视频输出不可用。"))
            return
        }
        session.addOutput(output)
        if camera.activeFormat.videoSupportedFrameRateRanges.contains(where: {
            $0.minFrameRate <= 12 && $0.maxFrameRate >= 12
        }), (try? camera.lockForConfiguration()) != nil {
            camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 12)
            camera.unlockForConfiguration()
        }
        if preview == nil {
            let request = VNDetectHumanHandPoseRequest()
            request.maximumHandCount = 2
            self.request = request
        }
        self.session = session
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(interrupted), name: name, object: session)
        }
        session.startRunning()
        send(session.isRunning ? .ready : .failed("摄像头启动失败，请稍后重试。"))
    }

    @objc private func interrupted() {
        send(.failed("摄像头连接中断，已停止采集。"))
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        let time = ProcessInfo.processInfo.systemUptime
        if let preview {
            guard session != nil, !presenting, time - lastTime >= 0.18, let buf = buffer.imageBuffer else {
                return
            }
            var frame: CGImage?
            guard VTCreateCGImageFromCVPixelBuffer(buf, options: nil, imageOut: &frame) == noErr, let frame else {
                return
            }
            lastTime = time
            presenting = true
            DispatchQueue.main.async { [self] in
                preview(frame)
                queue.async { [self] in presenting = false }
            }
            return
        }
        guard time - lastTime >= 0.075, let request, let image = CMSampleBufferGetImageBuffer(buffer) else {
            return
        }
        lastTime = time
        autoreleasepool {
            do {
                let sample = try Self.detect(in: image, using: request)
                errorCount = 0
                send(.frame(sample, time))
            } catch {
                errorCount += 1
                send(.frame(nil, time))
                if errorCount == 10 { send(.failed("手势识别不可用，请稍后再试。")) }
            }
        }
    }

    static func detect(in image: CVPixelBuffer, using request: VNDetectHumanHandPoseRequest) throws -> HandSample?
    {
        try VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request])
        let hands = request.results ?? []
        guard hands.count == 1, let hand = hands.first else { return nil }
        guard let points = try? hand.recognizedPoints(.all) else { return nil }
        typealias Joint = VNHumanHandPoseObservation.JointName
        func point(_ joint: Joint) -> CGPoint? {
            guard let p = points[joint], p.confidence >= 0.30 else { return nil }
            return p.location
        }
        guard let wrist = point(.wrist) else { return nil }
        let joints: [(Joint, Joint, Joint)] = [
            (.indexMCP, .indexPIP, .indexTip), (.middleMCP, .middlePIP, .middleTip),
            (.ringMCP, .ringPIP, .ringTip), (.littleMCP, .littlePIP, .littleTip),
        ]
        var fingers = [HandSample.Finger]()
        for (a, b, c) in joints {
            guard let base = point(a), let joint = point(b), let tip = point(c) else { return nil }
            fingers.append(.init(base, joint, tip))
        }
        return HandSample(wrist: wrist, fingers: fingers)
    }
}
