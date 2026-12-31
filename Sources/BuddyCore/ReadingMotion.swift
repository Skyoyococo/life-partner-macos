import Foundation

/// Constant physical rate across different timer coalescing and display refresh rates.
public struct ReadingMotion: Sendable {
    private var residual = 0.0
    public init() {}
    public mutating func pixels(rate: Int, distance: Double?, elapsed: Double) -> Int32 {
        let factor: Double
        if let distance {
            guard distance.isFinite, abs(distance) > 14 else {
                residual = 0
                return 0
            }
            factor = min(4, (abs(distance) - 14) / 60) * (distance > 0 ? 1 : -1)
        } else {
            factor = -1
        }
        guard elapsed.isFinite, elapsed > 0 else { return 0 }
        residual += Double(max(8, min(180, rate))) * factor * min(0.12, elapsed)
        let whole = Int32(residual.rounded(.towardZero))
        residual -= Double(whole)
        return whole
    }
}

/// Ignore trackpad inertia and high-resolution jitter over the pet.
public struct VolumeDial: Sendable {
    private var accumulated = 0.0
    private var last = -Double.infinity
    private var moved = -Double.infinity
    public init() {}
    public mutating func turn(delta: Double, precise: Bool, momentum: Bool, now: Double) -> Bool? {
        guard !momentum, now.isFinite, delta.isFinite, delta != 0 else { return nil }
        if now - moved > 0.3 || accumulated * delta < 0 { accumulated = 0 }
        moved = now
        accumulated += delta
        guard !precise || abs(accumulated) >= 16 else { return nil }
        accumulated = 0
        guard now - last >= (precise ? 0.12 : 0.055) else { return nil }
        last = now
        return delta > 0
    }
}
