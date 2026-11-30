import Foundation

/// Detects a horizontal "shake" while dragging: ≥ N direction reversals, each leg
/// ≥ minLeg points, all within `window` seconds. Pure value type → unit-testable.
struct ShakeDetector {
    struct Config: Equatable {
        var reversals: Int
        var minLeg: CGFloat
        var window: TimeInterval

        /// sensitivity 0 = hard to trigger, 1 = very sensitive.
        static func from(sensitivity s: Double) -> Config {
            let s = min(max(s, 0), 1)
            return Config(reversals: s > 0.66 ? 3 : 4,
                          minLeg: CGFloat(60 - 30 * s),     // 60 → 30 pt
                          window: 0.5 + 0.25 * s)           // 0.5 → 0.75 s
        }
    }

    var config: Config
    /// Furthest x reached in the current direction (the turning point candidate).
    private var extremeX: CGFloat?
    private var direction: CGFloat = 0       // -1 left, +1 right, 0 unknown
    private var reversalTimes: [TimeInterval] = []

    init(config: Config) { self.config = config }

    mutating func reset() {
        extremeX = nil
        direction = 0
        reversalTimes.removeAll(keepingCapacity: true)
    }

    /// Feed every drag event. Returns true exactly once when a shake completes.
    mutating func feed(x: CGFloat, time: TimeInterval) -> Bool {
        guard let extreme = extremeX else { extremeX = x; return false }
        let delta = x - extreme

        if direction == 0 {
            // First leg: establish a direction once we've moved far enough.
            guard abs(delta) >= config.minLeg else { return false }
            direction = delta > 0 ? 1 : -1
            extremeX = x
            return false
        }
        if delta * direction > 0 {
            extremeX = x                       // still moving the same way: extend the leg
            return false
        }
        guard abs(delta) >= config.minLeg else { return false }

        // Retreated far enough from the turning point → a real reversal.
        reversalTimes.append(time)
        direction = -direction
        extremeX = x

        reversalTimes.removeAll { time - $0 > config.window }
        if reversalTimes.count >= config.reversals {
            reset()
            return true
        }
        return false
    }
}
