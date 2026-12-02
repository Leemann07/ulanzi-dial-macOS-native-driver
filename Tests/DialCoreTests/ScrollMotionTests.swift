import Foundation

func testQueuedDetents() throws {
    var motion = DetentScrollMotion(now: 0)
    motion.add(pixels: 48)
    try expectEqual(motion.advance(to: 0), 0, "A detent needs elapsed time before its first pixel")
    let firstFrame = motion.advance(to: DetentScrollMotion.tickInterval)
    try expect((1..<48).contains(firstFrame), "First frame uses only part of a detent")
    motion.add(pixels: 48)
    let remainingFrames = (2...120).map { motion.advance(to: Double($0) * DetentScrollMotion.tickInterval) }
    try expectEqual(firstFrame + remainingFrames.reduce(0, +), 96, "Smooth scroll delivers both detents' full pixel distance")
    try expectEqual(motion.isIdle, true, "Smooth scroll stops when all distance is delivered")
}

func testScrollStall() throws {
    var stalledMotion = DetentScrollMotion(now: 0)
    for _ in 0..<100 { stalledMotion.add(pixels: 240) }
    let resumedFrame = stalledMotion.advance(to: 10)
    try expect((1...96).contains(resumedFrame), "The first frame after a stall stays bounded")
    let stalledFrames = (1...120).map { stalledMotion.advance(to: 10 + Double($0) * DetentScrollMotion.tickInterval) }
    try expectEqual(resumedFrame + stalledFrames.reduce(0, +), 960, "Stalled scroll does not accumulate an unbounded backlog")
    try expectEqual(stalledMotion.isIdle, true, "The capped backlog drains")
}
