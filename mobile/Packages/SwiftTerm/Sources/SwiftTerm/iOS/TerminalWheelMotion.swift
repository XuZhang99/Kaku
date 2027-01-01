import Foundation

/// Mouse-reporting programs can only scroll in whole wheel ticks. Keep
/// fractional movement locally, including when a flick crosses frame rates.
struct TerminalWheelMotion {
    private var translation: CGFloat = 0
    private var travel: CGFloat = 0
    private var remainder: CGFloat = 0
    private var speed: CGFloat = 0
    var isCoasting: Bool { speed != 0 }

    mutating func drag(to offset: CGFloat, rowHeight: CGFloat) -> Int {
        guard rowHeight > 0 else { return 0 }
        let delta = (offset - translation) / rowHeight
        translation = offset
        if travel * delta < 0 {
            travel = 0
            remainder = 0
        }
        travel += delta
        return ticks(for: delta)
    }

    mutating func release(velocity: CGFloat, rowHeight: CGFloat) {
        // Do not turn a precision drag, pause or last-moment reversal into a flick.
        guard rowHeight > 0, abs(travel) >= 1.5, abs(velocity) >= 400, velocity * travel > 0,
              abs(velocity) / rowHeight > 4 else { return }
        speed = min(96, max(-96, velocity / rowHeight))
    }

    mutating func advance(by interval: TimeInterval) -> Int {
        guard isCoasting, interval > 0 else { return 0 }
        guard interval <= 0.1 else { speed = 0; return 0 }
        // Integrate the decay over real elapsed time. Limit the tail to
        // about half a second and at most 14 additional ticks per flick.
        let decay: CGFloat = 7
        let next = max(4, abs(speed) * exp(-decay * CGFloat(interval)))
        let delta = (abs(speed) - next) / decay * (speed > 0 ? 1 : -1)
        speed = next == 4 ? 0 : (speed > 0 ? next : -next)
        return ticks(for: delta)
    }

    private mutating func ticks(for delta: CGFloat) -> Int {
        remainder += delta
        let whole = remainder.rounded(.towardZero)
        remainder -= whole
        // Discard overshoot instead of queuing stale events on a slow link.
        return Int(min(8, max(-8, whole)))
    }
}
