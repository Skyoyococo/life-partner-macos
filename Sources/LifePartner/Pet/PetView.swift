import AppKit
import BuddyCore

@MainActor
final class PetView: CanvasView {
    let pack: PetPack?
    let buddy: Buddy
    private var tiles: [Int: CGImage] = [:]
    private var timer: Timer?
    private var idleLayer: CALayer?
    private var wardrobe: CALayer?
    var costume: PetLook? {
        didSet {
            guard costume != oldValue else { return }
            wardrobe?.removeFromSuperlayer()
            wardrobe = nil
            guard let costume, let art = QingWardrobe.ornament(costume) else { return }
            wantsLayer = true
            let ornament = CALayer()
            ornament.contents = art
            ornament.contentsGravity = .resizeAspect
            ornament.zPosition = 2
            ornament.frame = bounds
            layer?.addSublayer(ornament)
            wardrobe = ornament
            placeCostume()
        }
    }
    override func layout() {
        super.layout()
        placeCostume()
    }
    private func placeCostume() {
        guard let wardrobe else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wardrobe.frame = bounds
        wardrobe.isHidden = job != nil || hoveringDrop || dragging || tapStart != nil
        CATransaction.commit()
    }
    private var displayedFrame: Int?
    weak var ring: ToolRing?
    private var pressed: (point: NSPoint, origin: NSPoint)?
    private var dragging = false
    private var tapStart: TimeInterval?
    private var start = ProcessInfo.processInfo.systemUptime
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var cycleSeconds: Int?
    var canAnimate = true
    var reminding = false { didSet { if oldValue != reminding { updateAnimation() } } }
    var bagCount = 0 {
        didSet {
            if (oldValue == 0) != (bagCount == 0) { updateAnimation() }
            needsDisplay = true
        }
    }
    private var dial = VolumeDial()
    var adjustVolume: ((Bool) -> Void)?
    override func scrollWheel(with event: NSEvent) {
        guard let adjustVolume, !sleeping, !hoveringDrop, pressed == nil,
            event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
            abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
        if let up = dial.turn(
            delta: delta, precise: event.hasPreciseScrollingDeltas, momentum: !event.momentumPhase.isEmpty,
            now: event.timestamp)
        {
            adjustVolume(up)
        }
    }
    var receive: ((NSPasteboard) -> Bool)?
    var openBag: () -> Void = {}
    var openJob: () -> Void = {}
    var groupProgress: [Bool?] = [] {
        didSet {
            if oldValue != groupProgress {
                updateAnimation()
                needsDisplay = true
            }
        }
    }
    var job: DutyPhase? { didSet { if oldValue != job { updateAnimation() } } }
    private var jobArea: NSRect { NSRect(x: 0, y: bounds.maxY - 28, width: 36, height: 28) }
    var sleeping = false { didSet { if oldValue != sleeping { updateAnimation() } } }
    private var hoveringDrop = false { didSet { if oldValue != hoveringDrop { updateAnimation() } } }
    private var reaction = "tap"
    private var badge: NSRect { NSRect(x: max(0, bounds.width - 35), y: 2, width: 34, height: 23) }
    var moved: (NSPoint, Bool) -> Void = { _, _ in }
    var pressedDown: () -> Void = {}
    var clicked: (Int) -> Void = { _ in }
    var context: () -> NSMenu? = { nil }

    init(pack: PetPack?, buddy: Buddy) {
        self.pack = pack
        legacyQing = Self.supplementalFrames(pack)
        self.buddy = buddy
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func rightMouseDown(with event: NSEvent) {
        let wasHolding = pressed != nil
        interruptPress()
        cancelClick()
        if wasHolding { return }
        if let menu = context() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard receive != nil, let kind = DropKind.detect(sender.draggingPasteboard), let window else { return [] }
        hoveringDrop = true
        ring?.beginDrop(kind, at: window.convertPoint(toScreen: sender.draggingLocation))
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard receive != nil, hoveringDrop else { return [] }
        if let window, let ring, ring.showingDrop {
            _ = ring.dragSelection(
                at: window.convertPoint(toScreen: sender.draggingLocation),
                board: sender.draggingPasteboard, release: false)
        }
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        hoveringDrop = false
        ring?.withdrawPendingDrop()
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        hoveringDrop = false
        ring?.endDrop()
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hoveringDrop = false
        if let window, let ring, ring.showingDrop {
            return ring.dragSelection(
                at: window.convertPoint(toScreen: sender.draggingLocation),
                board: sender.draggingPasteboard, release: true)
        }
        ring?.withdrawPendingDrop()
        return receive?(sender.draggingPasteboard) ?? false
    }
    private func cancelClick() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(single), object: nil)
    }
    @objc private func single() { clicked(1) }
    func interruptPress() {
        ring?.withdrawPetPress()
        pressed = nil
        if dragging {
            dragging = false
            updateAnimation()
        }
    }
    override func mouseDown(with event: NSEvent) {
        if pressed != nil { interruptPress() }
        pressedDown()
        cancelClick()
        if job != nil, jobArea.contains(convert(event.locationInWindow, from: nil)) {
            openJob()
            return
        }
        if bagCount > 0, badge.contains(convert(event.locationInWindow, from: nil)) {
            openBag()
            return
        }
        guard let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        pressed = (point, window.frame.origin)
        dragging = false
        ring?.pressPet(at: point, option: event.modifierFlags.contains(.option))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let pressed, let window else { return }
        let p = window.convertPoint(toScreen: event.locationInWindow)
        if ring?.selectFromPet(at: p, release: false) == true { return }
        let dx = p.x - pressed.point.x
        let dy = p.y - pressed.point.y
        if !dragging {
            guard hypot(dx, dy) >= 4 else { return }
            ring?.withdrawPetPress()
            dragging = true
            updateAnimation()
        }
        moved(NSPoint(x: pressed.origin.x + dx, y: pressed.origin.y + dy), false)
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed != nil, let window else { return }
        pressed = nil
        let point = window.convertPoint(toScreen: event.locationInWindow)
        if ring?.selectFromPet(at: point, release: true) == true { return }
        ring?.withdrawPetPress()
        if dragging {
            dragging = false
            moved(window.frame.origin, true)
            updateAnimation()
            return
        }
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if event.clickCount == 2 {
            clicked(2)
        } else if event.clickCount <= 1 {
            perform(#selector(single), with: nil, afterDelay: NSEvent.doubleClickInterval)
        }
    }

    private var animated: Bool {
        canAnimate && !sleeping && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private let legacyQing: [String: [Int]]
    private static func supplementalFrames(_ pack: PetPack?) -> [String: [Int]] {
        guard let info = pack?.manifest, info.name == "小青", info.frameWidth == 212, info.frameHeight == 188,
            info.states["sleep"] == nil, let frames = info.states["idle"], frames.count == 72, frames[56] == 56
        else { return [:] }
        return ["sleep": [frames[56]], "wake": Array(frames[56...63]), "point": Array(frames[1...11])]
    }
    private var tapDuration: TimeInterval {
        guard let info = pack?.manifest,
            let frames = info.states[reaction] ?? legacyQing[reaction] ?? info.states["tap"]
        else { return 0.6 }
        return Double(frames.count) / Double(info.fps)
    }
    private var state: String {
        if sleeping { return "sleep" }
        if dragging { return "drag" }
        if tapStart != nil {
            return pack?.manifest.states[reaction] == nil && legacyQing[reaction] == nil ? "tap" : reaction
        }
        return reminding ? "remind" : bagCount > 0 ? "carry" : "idle"
    }
    func react(_ action: String = "tap") {
        if animated {
            reaction = action
            tapStart = now
            updateAnimation()
        }
    }
    func restart() {
        start = now
        updateAnimation()
    }
    func stop() {
        ring?.endDrop()
        hoveringDrop = false
        interruptPress()
        cancelClick()
        costume = nil
        removeIdleFrame()
        timer?.invalidate()
        timer = nil
        tapStart = nil
    }
    var animating: Bool { timer != nil }
    private func removeIdleFrame() {
        idleLayer?.removeFromSuperlayer()
        idleLayer = nil
        displayedFrame = nil
    }

    // A cropped CGImage still shares the whole sprite sheet. Give the compositor
    // one independent frame. Larger packs stay on the normal draw path.
    private func showIdleFrame() -> Bool {
        guard let pack, let frames = pack.manifest.states["idle"] else { return false }
        let info = pack.manifest
        let index = frames[Int((now - start) * Double(info.fps)) % frames.count]
        guard index != displayedFrame else { return true }
        let w = info.frameWidth
        let h = info.frameHeight
        guard w * h <= 262_144, let tile = crop(index, in: pack),
            let buffer = CGContext(
                data: nil, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return false }
        buffer.draw(tile, in: .init(x: 0, y: 0, width: w, height: h))
        guard let pixels = buffer.makeImage() else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if idleLayer == nil {
            wantsLayer = true
            guard let layer else { return false }
            let sprite = CALayer()
            sprite.name = "Idle sprite"
            let scale = min(bounds.width / CGFloat(w), bounds.height / CGFloat(h))
            sprite.bounds = CGRect(x: 0, y: 0, width: CGFloat(w) * scale, height: CGFloat(h) * scale)
            sprite.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer.addSublayer(sprite)
            idleLayer = sprite
        }
        idleLayer?.contents = pixels
        displayedFrame = index
        return true
    }
    func updateAnimation() {
        placeCostume()
        removeIdleFrame()
        timer?.invalidate()
        timer = nil
        if !animated { tapStart = nil }
        needsDisplay = true
        guard animated, window?.isVisible == true, window?.occlusionState.contains(.visible) == true else {
            return
        }
        let info = pack?.manifest
        let frames = info?.states[state] ?? info?.states["idle"]
        guard info?.cycle != nil || (frames?.count ?? 0) > 1 || tapStart != nil else { return }
        if state == "idle", job == nil, groupProgress.isEmpty, !hoveringDrop, info?.cycle == nil,
            (frames?.count ?? 0) > 1
        {
            _ = showIdleFrame()
        }
        let fps = tapStart == nil ? info?.fps ?? 5 : max(15, info?.fps ?? 0)
        let tick = Timer(
            timeInterval: 1 / Double(fps), target: self, selector: #selector(step), userInfo: nil, repeats: true)
        tick.tolerance = tick.timeInterval * 0.16
        RunLoop.main.add(tick, forMode: .common)
        timer = tick
    }
    // Under memory pressure ImageIO may need to decode an entire sheet to draw
    // one tile. Back off only the next idle tick. Never cache the whole animation
    // or slow down clicks, reminders or drag feedback.
    static func idleDelay(drawTime: TimeInterval, interval: TimeInterval) -> TimeInterval? {
        guard drawTime > interval * 0.08, interval < 0.4 else { return nil }
        return min(0.4, drawTime * 12.5)
    }
    @objc private func step() {
        if let tapStart, now - tapStart >= tapDuration {
            self.tapStart = nil
            updateAnimation()
        }
        if !animated { updateAnimation() }
        if idleLayer != nil {
            let before = CACurrentMediaTime()
            if showIdleFrame() {
                if let timer,
                    let delay = Self.idleDelay(
                        drawTime: CACurrentMediaTime() - before, interval: timer.timeInterval)
                {
                    timer.fireDate = Date(timeIntervalSinceNow: delay)
                }
                return
            }
            removeIdleFrame()
        }
        needsDisplay = true
    }
    private func crop(_ index: Int, in pack: PetPack) -> CGImage? {
        let w = pack.manifest.frameWidth
        let h = pack.manifest.frameHeight
        let columns = pack.bitmap.width / w
        return pack.bitmap.cropping(
            to: CGRect(x: index % columns * w, y: index / columns * h, width: w, height: h))
    }
    private func tile(_ index: Int, in pack: PetPack, at offset: CGFloat = 0) {
        let info = pack.manifest
        let w = info.frameWidth
        let h = info.frameHeight
        if tiles[index] == nil { tiles[index] = crop(index, in: pack) }
        guard let cg = NSGraphicsContext.current?.cgContext, let tile = tiles[index] else { return }
        cg.saveGState()
        cg.translateBy(x: 0, y: CGFloat(h) + offset)
        cg.scaleBy(x: 1, y: -1)
        cg.draw(tile, in: CGRect(x: 0, y: 0, width: w, height: h))
        cg.restoreGState()
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        if idleLayer != nil { return }
        let t = animated ? now - start : 0
        if job == .failed && !sleeping && pack?.manifest.name == "小青" {
            NSGraphicsContext.current?.cgContext.saveGState()
            NSGraphicsContext.current?.cgContext.translateBy(x: bounds.midX, y: bounds.midY)
            NSGraphicsContext.current?.cgContext.rotate(by: -0.44)
            NSGraphicsContext.current?.cgContext.translateBy(x: -bounds.midX, y: -bounds.midY)
            render(elapsed: 0)
            decorateJob(t)
            NSGraphicsContext.current?.cgContext.restoreGState()
        } else {
            render(elapsed: t)
            if !sleeping { decorateJob(t) }
        }
        if !groupProgress.isEmpty, !sleeping {
            let step = min(9, (bounds.width - 10) / CGFloat(groupProgress.count))
            let width = step * CGFloat(groupProgress.count) + 6
            let x = bounds.midX - width / 2
            box(NSRect(x: x, y: 1, width: width, height: 14), 7, .ink, border: .white)
            for (i, result) in groupProgress.enumerated() {
                let color =
                    result == true ? NSColor(0x67E8AB) : result == false ? NSColor(0xFF9978) : NSColor.white
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 4 + CGFloat(i) * step, y: 5, width: step - 2, height: 6)).fill()
            }
        }
        if let job, !sleeping {
            box(jobArea.insetBy(dx: 2, dy: 2), 11, job == .failed ? NSColor(0xA54432) : .ink, border: .white)
            symbol(job.icon, jobArea, 12, .white)
        }
        if sleeping {
            text("z Z", NSRect(x: 3, y: 0, width: 37, height: 25), 16, .bold, NSColor(0x476795), .center)
        }
        if hoveringDrop {
            box(bounds.insetBy(dx: 2, dy: 2), 14, NSColor(0x74D4A9, 0.24), border: .accent)
            symbol("plus.circle.fill", bounds, 24, .accent)
        } else if bagCount > 0 {
            box(badge, 11, .ink, border: .white)
            symbol("backpack.fill", NSRect(x: badge.minX + 3, y: badge.minY, width: 13, height: 23), 10, .white)
            text(
                String(bagCount), NSRect(x: badge.minX + 15, y: badge.minY, width: 16, height: 23), 10, .bold,
                .white, .center)
        }
    }
    private func decorateJob(_ t: TimeInterval) {
        guard let job, bounds.width > 54 else { return }
        let w = bounds.width
        let h = bounds.height
        let qing = pack?.manifest.name == "小青"
        let p = NSRect(x: w * 0.62, y: h * 0.06, width: w * 0.27, height: h * 0.24)
        switch job {
        case .thinking:
            box(p, p.height * 0.36, .white, border: .ink)
            for j in 0..<3 {
                let lift = canAnimate && animated ? max(0, sin(t * 5 - Double(j) * 1.4)) * 0.17 : 0
                box(
                    NSRect(
                        x: p.minX + (0.2 + CGFloat(j) * 0.23) * p.width, y: p.midY - lift * p.height,
                        width: w * 0.04, height: w * 0.04), 4, .ink)
            }
        case .working:
            if qing {
                let hat = NSRect(x: w * 0.16, y: 1, width: w * 0.37, height: h * 0.14)
                box(hat, hat.height * 0.55, NSColor(0xFFCC4F), border: .ink)
                box(
                    NSRect(x: w * 0.12, y: h * 0.11, width: w * 0.46, height: h * 0.045), 4, NSColor(0xFFA633),
                    border: .ink)
                box(NSRect(x: w * 0.325, y: 0, width: w * 0.034, height: h * 0.11), 2, NSColor(0xFFF5C3))
            }
            let key = NSRect(x: w * 0.36, y: h * 0.64, width: w * 0.43, height: h * 0.19)
            box(key, 5, .ink, border: .white)
            for r in 0..<2 {
                for j in 0..<5 {
                    let x = key.minX + key.width * (0.10 + Double(j) * 0.17)
                    let y = key.minY + key.height * (0.20 + Double(r) * 0.37)
                    box(
                        NSRect(x: x, y: y, width: key.width * 0.12, height: key.height * 0.24), 1,
                        (Int(t * 8) % 10 == r * 5 + j) ? NSColor(0xFFB636) : NSColor(0xCCF4DF))
                }
            }
        case .waiting:
            box(p, p.height * 0.47, NSColor(0xFFDC74), border: .ink)
            text("!", p, w * 0.16, .heavy, .ink, .center)
        case .complete:
            let parcel = NSRect(x: w * 0.29, y: h * 0.42, width: w * 0.28, height: h * 0.23)
            box(parcel, 4, NSColor(0xEBA66A), border: .ink)
            box(
                NSRect(x: parcel.midX - w * 0.025, y: parcel.minY, width: w * 0.05, height: parcel.height), 1,
                NSColor(0xFFF2CC))
            box(NSRect(x: parcel.minX, y: parcel.midY, width: parcel.width, height: h * 0.025), 1, .ink)
        case .failed:
            if qing {
                for x in [0.207, 0.429] {
                    let eye = NSRect(x: w * x - w * 0.065, y: h * 0.222, width: w * 0.134, height: h * 0.14)
                    box(eye, eye.height / 2, NSColor(0x94F7B2))
                    symbol("xmark", eye, w * 0.09, .ink, .heavy)
                }
            }
        case .ended: break
        }
    }
    func render(elapsed: TimeInterval) {
        let tapped = tapStart.map { max(0, now - $0) }
        let jump = tapped.map { sin(.pi * min(1, $0 / tapDuration)) } ?? 0
        guard let pack, let cg = NSGraphicsContext.current?.cgContext else {
            buddy.draw(
                bounds.insetBy(dx: 4, dy: 4), jump: jump, decorated: reminding || jump > 0,
                asleep: dragging || sleeping)
            return
        }
        cg.saveGState()
        defer { cg.restoreGState() }
        let info = pack.manifest
        let w = CGFloat(info.frameWidth)
        let h = CGFloat(info.frameHeight)
        let scale = min(bounds.width / w, bounds.height / h)
        cg.translateBy(x: bounds.midX, y: bounds.midY - jump * 3)
        cg.rotate(by: (info.cycle?.rotation ?? 0) * .pi / 180)
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: -w / 2, y: -h / 2)
        cg.interpolationQuality = scale < 0.6 ? .high : .medium
        // Earlier 小青 packs predate the sleep state. Their blink at 4.67 s is a closed-eye pose.
        let frames = info.states[state] ?? legacyQing[state] ?? info.states["idle"]!
        let index = frames[Int((tapped ?? elapsed) * Double(info.fps)) % frames.count]
        guard let cycle = info.cycle else {
            tile(index, in: pack)
            return
        }
        let p = cycle.progress(elapsed: elapsed, seconds: cycleSeconds)
        let offset = CGFloat(cycle.toY - cycle.fromY) * p
        let edge = CGFloat(cycle.fromY) + offset
        cg.saveGState()
        cg.clip(to: CGRect(x: 0, y: edge, width: w, height: h - edge))
        tile(index, in: pack)
        cg.restoreGState()
        if p < 1 {
            let phase = elapsed.truncatingRemainder(dividingBy: Double(cycleSeconds ?? cycle.seconds))
            let tip = cycle.overlay[Int(phase * Double(info.fps)) % cycle.overlay.count]
            tile(tip, in: pack, at: offset)
        }
    }
}
