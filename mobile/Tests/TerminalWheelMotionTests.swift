import Foundation

@main
enum TerminalWheelMotionTests {
    static func main() {
        var motion = TerminalWheelMotion()
        precondition(motion.drag(to: 12, rowHeight: 20) == 0)
        precondition(motion.drag(to: 22, rowHeight: 20) == 1)
        precondition(motion.drag(to: 39, rowHeight: 20) == 0)
        precondition(motion.drag(to: 19, rowHeight: 20) == -1)
        motion.release(velocity: -900, rowHeight: 20)
        precondition(!motion.isCoasting) // only one row in the new direction
        precondition(motion.drag(to: -41, rowHeight: 20) == -3)
        motion.release(velocity: 900, rowHeight: 20)
        precondition(!motion.isCoasting)
        motion.release(velocity: -200, rowHeight: 20)
        precondition(!motion.isCoasting)
        motion.release(velocity: -900, rowHeight: 20)
        precondition(motion.isCoasting)
        precondition(motion.advance(by: 0.2) == 0 && !motion.isCoasting)
        precondition(motion.drag(to: 1900, rowHeight: 20) == 8)
        precondition(motion.drag(to: 1900, rowHeight: 20) == 0)

        func flick(_ velocity: CGFloat, hz: Int) -> Int {
            var motion = TerminalWheelMotion()
            _ = motion.drag(to: velocity > 0 ? 60 : -60, rowHeight: 20)
            motion.release(velocity: velocity, rowHeight: 20)
            var ticks = 0
            for _ in 0..<(hz / 2) {
                let count = motion.advance(by: 1 / Double(hz))
                precondition(abs(count) <= 4 && CGFloat(count) * velocity >= 0)
                ticks += count
            }
            precondition(!motion.isCoasting && (1...14).contains(abs(ticks)))
            return ticks
        }
        for speed: CGFloat in [450, 900, 1800, 5000] {
            let distance = flick(speed, hz: 60)
            precondition(distance == flick(speed, hz: 120))
            precondition(distance == -flick(-speed, hz: 30))
        }
        print("PASS: fractional wheel travel, reversals, slow drags, stalled frames and 30/60/120 Hz flicks")
    }
}
