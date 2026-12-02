import Foundation

struct VirtualShuttleScrollMotion {
    static let tickInterval: TimeInterval = 1 / 60
    private static let zoneSpeeds: [Double] = [80, 160, 300, 520, 820, 1_250, 1_850]

    var targetSpeed: Double
    private var speed = 0.0
    private var remainder = 0.0
    private var lastTick: TimeInterval

    init(targetSpeed: Double, now: TimeInterval) {
        self.targetSpeed = targetSpeed
        lastTick = now
    }

    static func targetSpeed(for zone: Int, pixels: Int) -> Double {
        guard zone != 0, VirtualShuttleControl.zoneRange.contains(zone) else { return 0 }
        let range = DetentScrollMotion.pixelsPerStepRange
        return zoneSpeeds[abs(zone) - 1] * Double(min(max(pixels, range.lowerBound), range.upperBound)) / 48
    }

    mutating func advance(to now: TimeInterval) -> Int {
        guard now > lastTick else { return 0 }
        // Carry fractional pixels between frames without catching up after a stalled run loop.
        let elapsed = min(now - lastTick, Self.tickInterval * 3)
        lastTick = now
        let previous = speed
        speed += (targetSpeed - speed) * (1 - exp(-elapsed / 0.065))
        remainder += (previous + speed) / 2 * elapsed
        let pixels = Int(remainder)
        remainder -= Double(pixels)
        return pixels
    }
}
