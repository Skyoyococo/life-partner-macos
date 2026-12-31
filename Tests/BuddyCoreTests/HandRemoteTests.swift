import Foundation
import Testing

@testable import BuddyCore

private func awakened(_ settings: HandSettings = .init()) -> HandRecognizer {
    var engine = HandRecognizer(settings: settings)
    for i in 0...7 {
        let result = engine.accept(.init(.palm, y: 0.45), at: Double(i) / 10)
        #expect(result == nil)
    }
    #expect(engine.awake)
    return engine
}

@Test func handGeometry() {
    for shape in HandShape.allCases {
        for mirrored in [false, true] {
            let fingers = (0..<4).map { i -> HandSample.Finger in
                let x = 0.5 + (Double(i) - 1.5) * (mirrored ? -0.03 : 0.03)
                let extended = shape.rawValue & (1 << i) != 0
                return .init(
                    CGPoint(x: x, y: 0.5), CGPoint(x: x, y: 0.54),
                    CGPoint(x: x, y: extended ? 0.58 : 0.46))
            }
            #expect(HandSample(wrist: CGPoint(x: 0.5, y: 0.4), fingers: fingers)?.shape == shape)
            #expect(HandSample(wrist: CGPoint(x: 0.5, y: 0.49), fingers: fingers) == nil)
            #expect(HandSample(wrist: CGPoint(x: 0.5, y: 0.6), fingers: fingers) == nil)
            #expect(HandSample(wrist: CGPoint(x: 0.5, y: 0.4), fingers: Array(fingers.prefix(3))) == nil)
        }
    }
}

@Test func handNeedsPalmAndFreshFrames() {
    var engine = HandRecognizer(settings: .init())
    for i in 0...20 {
        let action = engine.accept(.init(.fist, y: 0.42), at: Double(i) / 10)
        #expect(action == nil)
    }
    for t in [2.1, 2.4, 3.0, 3.1, 3.25, 3.4] {
        _ = engine.accept(.init(.palm, y: 0.5), at: t)
    }
    #expect(!engine.awake)
    engine = awakened()
    _ = engine.accept(nil, at: 2.3)
    #expect(!engine.awake)
    _ = engine.accept(.init(.palm, y: 0.4), at: 2.4)
    _ = engine.accept(.init(.palm, y: 0.4), at: 2.25)
    _ = engine.accept(.init(.palm, y: 0.4), at: 2.71)
    #expect(!engine.awake)
    engine = awakened()
    for i in 8...92 { _ = engine.accept(.init(.little, y: 0.5), at: Double(i) / 10) }
    #expect(!engine.awake)
}

@Test func handHeldFistTogglesOnceAndRearms() {
    var engine = awakened()
    func hold(_ steps: ClosedRange<Int>, _ shape: HandShape) -> [RemoteAction] {
        steps.compactMap { engine.accept(.init(shape, y: 0.45), at: Double($0) / 10) }
    }
    #expect(hold(8...48, .fist) == [.toggle])
    #expect(engine.needsReset)
    #expect(hold(49...50, .palm).isEmpty)
    #expect(hold(51...60, .fist).isEmpty)
    #expect(hold(61...64, .palm).isEmpty)
    #expect(!engine.needsReset)
    #expect(hold(65...72, .fist) == [.toggle])
}

@Test func handSwipeDirectionsAndBounds() {
    for (shape, direction, expected) in [
        (HandShape.index, 1.0, RemoteAction.scrollDown), (.index, -1.0, .scrollUp),
        (.pair, 1.0, .louder), (.pair, -1.0, .quieter),
    ] {
        var engine = awakened()
        let distances = [0.0, 0.03, 0.11, 0.0, 0.22, 0.33, 0.44]
        let results = distances.enumerated().compactMap { i, distance in
            engine.accept(.init(shape, y: 0.5 + direction * distance), at: 0.8 + Double(i) * 0.25)
        }
        #expect(results == [expected, expected, expected])
        #expect(engine.needsReset)
    }
}

@Test func handStopRequiresDeliberateHold() {
    var engine = awakened()
    for i in 8...19 {
        let sample: HandSample? = i == 13 ? nil : .init(.three, y: 0.4)
        #expect(engine.accept(sample, at: Double(i) / 10) == nil)
    }
    #expect(engine.accept(.init(.three, y: 0.4), at: 2.1) == .stop)
    #expect(engine.accept(.init(.three, y: 0.4), at: 2.4) == nil)
}

@Test func customHandRules() throws {
    var settings = HandSettings()
    settings.bindings[5] = .init(.three, .hold, .mute)
    settings.bindings[1] = .init(.index, .up, .toggle)
    settings.sensitivity = .high
    settings.minutes = 15
    settings.feedback = false
    #expect(settings.problem == nil)
    let restored = try JSONDecoder().decode(HandSettings.self, from: JSONEncoder().encode(settings))
    #expect(restored == settings)
    var engine = awakened(restored)
    let actions = (8...16).compactMap { engine.accept(.init(.three, y: 0.4), at: Double($0) / 10) }
    #expect(actions == [.mute])
    engine = awakened(restored)
    _ = engine.accept(.init(.index, y: 0.5), at: 0.8)
    #expect(engine.accept(.init(.index, y: 0.56), at: 1.0) == .toggle)
    #expect(engine.accept(.init(.index, y: 0.68), at: 1.3) == nil)
    settings.bindings[5] = .init(.index, .hold, .louder)
    #expect(settings.problem != nil)
    settings.bindings[5] = .init(.index, .up, .quieter)
    #expect(settings.problem != nil)
    settings.bindings[5].action = .off
    #expect(settings.problem == nil)
    settings.bindings[1] = .init(.palm, .hold, .stop)
    #expect(settings.problem != nil)
    settings.bindings = []
    #expect(settings.problem != nil)
}
