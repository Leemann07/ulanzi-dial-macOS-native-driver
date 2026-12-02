func testContinuousScroll() throws {
    let slower = VirtualShuttleScrollMotion.targetSpeed(for: 1, pixels: 48)
    let quicker = VirtualShuttleScrollMotion.targetSpeed(for: -7, pixels: 48)
    try expectEqual(slower, 80, "The first zone is fine-grained")
    try expectEqual(quicker, 1850, "The outer zone matches the Shuttle speed scale in either direction")
    try expectEqual(VirtualShuttleScrollMotion.targetSpeed(for: 7, pixels: 96), quicker * 2, "Scale speed by the requested pixel setting")
    try expectEqual(VirtualShuttleScrollMotion.targetSpeed(for: 0, pixels: 48), 0, "Center never repeats")

    var motion = VirtualShuttleScrollMotion(targetSpeed: slower, now: 0)
    let interval = VirtualShuttleScrollMotion.tickInterval
    var total = 0
    for frame in 1...60 { total += motion.advance(to: Double(frame) * interval) }
    try expect((68...79).contains(total), "Fractional pixels accumulate while velocity settles")
    try expect(motion.advance(to: 1) == 0, "A repeated timer timestamp doesn't emit pixels")

    motion.targetSpeed = quicker
    let next = motion.advance(to: 1 + interval)
    try expect(next > 0 && next < Int(quicker * interval), "A new zone adjusts existing velocity smoothly")
    let afterStall = motion.advance(to: 10)
    try expect(afterStall > 0 && afterStall < 100, "A stall is capped to a short frame interval")
}
