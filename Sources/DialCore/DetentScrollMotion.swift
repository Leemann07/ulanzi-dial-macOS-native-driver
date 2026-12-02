import Foundation

struct DetentScrollMotion {
    static let tickInterval: TimeInterval = 1 / 60
    static let pixelsPerStepRange = 1...240

    private static let maximumPendingPixels = 960
    private static let maximumPixelsPerFrame = 96
    private static let settlingTime: TimeInterval = 0.045

    private var pendingPixels = 0
    private var fractionalPixel = 0.0
    private var lastTick: TimeInterval

    init(now: TimeInterval) {
        lastTick = now
    }

    var isIdle: Bool { pendingPixels == 0 }

    mutating func add(pixels: Int) {
        let step = min(max(pixels, Self.pixelsPerStepRange.lowerBound), Self.pixelsPerStepRange.upperBound)
        pendingPixels = min(pendingPixels + step, Self.maximumPendingPixels)
    }

    mutating func advance(to now: TimeInterval) -> Int {
        guard !isIdle, now > lastTick else { return 0 }
        // Spread each detent across a few frames while carrying fractional pixels forward.
        // A run-loop pause leaves the remaining distance queued for later frames.
        let elapsed = min(now - lastTick, Self.tickInterval * 2)
        lastTick = now
        let eased = Double(pendingPixels) * (1 - exp(-elapsed / Self.settlingTime)) + fractionalPixel
        let whole = Int(eased)
        fractionalPixel = eased - Double(whole)
        let pixels = min(pendingPixels, whole, Self.maximumPixelsPerFrame)
        pendingPixels -= pixels
        return pixels
    }
}
