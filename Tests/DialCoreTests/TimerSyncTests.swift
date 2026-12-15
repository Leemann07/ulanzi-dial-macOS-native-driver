import Foundation

private extension D100HTimerSync {
    mutating func sent(at now: ContinuousClock.Instant, ready: Bool = true) -> Data? {
        var packet: Data?
        flush(now: now) { command in
            if ready { packet = command.packet }
            return ready
        }
        return packet
    }
}

func testTimerVerification() throws {
    let now = ContinuousClock.now
    for timer in D100HTimer.allCases {
        let other: D100HTimer = timer == .standby ? .sleep : .standby
        var sync = D100HTimerSync(timer, now: now)
        try expect(!sync.set(0, now: now), "Never apply a default before reading the timer")
        try expectEqual(sync.sent(at: now), D100HProtocol.Command.readTimer(timer).packet, "Read on connect")
        sync.receive(.timer(other, seconds: 20), now: now)
        try expectEqual(sync.seconds, nil, "Ignore another timer's reply")
        sync.receive(.timer(timer, seconds: 71), now: now)
        try expectEqual(sync.seconds, 71, "Keep a nonstandard duration exactly")
        try expect(!sync.set(UInt32.max, now: now), "Reject an invalid duration")
        try expect(!sync.set(11, now: now), "Reject unsupported presets")
        try expectEqual(sync.sent(at: now), nil, "Leave the existing value alone")
        try expect(sync.set(0, now: now), "Accept Off")
        try expect(sync.set(0, now: now), "Ignore duplicate requests")
        try expect(!sync.set(3600, now: now), "Reject conflicting changes while busy")
        try expectEqual(sync.sent(at: now, ready: false), nil, "Wait for Bluetooth capacity")
        sync.receive(.timerAcknowledged(timer, seconds: 0), now: now)
        try expectEqual(sync.sent(at: now), D100HProtocol.Command.setTimer(timer, seconds: 0).packet, "Write once")
        sync.receive(.timer(timer, seconds: 0), now: now)
        sync.receive(.timerAcknowledged(timer, seconds: 60), now: now)
        sync.receive(.timerAcknowledged(other, seconds: 0), now: now)
        try expectEqual(sync.sent(at: now), nil, "Ignore stale reads and unrelated acknowledgements")
        sync.receive(.timerAcknowledged(timer, seconds: 0), now: now)
        try expectEqual(sync.sent(at: now), D100HProtocol.Command.readTimer(timer).packet, "Verify after acknowledgement")
        try expectEqual(sync.seconds, 71, "Do not treat the acknowledgement as a confirmed change")
        try expectEqual(sync.update, .pending(0), "Keep the picker busy until verification")
        sync.receive(.timer(timer, seconds: 0), now: now)
        try expectEqual(sync.seconds, 0, "Confirm Off")
        try expectEqual(sync.update, nil, "Release the picker")
        try expect(sync.set(0, now: now), "Accept unchanged values")
        try expectEqual(sync.sent(at: now), nil, "Skip redundant writes")
    }
}

func testTimerRecovery() throws {
    let now = ContinuousClock.now
    let later = now.advanced(by: .seconds(4))
    var sync = D100HTimerSync(.sleep, now: now)
    let query = D100HProtocol.Command.readTimer(.sleep).packet
    _ = sync.sent(at: now)
    sync.receive(.timer(.sleep, seconds: 3600), now: now)
    try expect(sync.set(7200, now: now), "Start a change")
    _ = sync.sent(at: now)
    try expectEqual(sync.sent(at: later), query, "Recover from a lost acknowledgement with a read")
    sync.receive(.timer(.sleep, seconds: 10800), now: later)
    try expectEqual(sync.seconds, 10800, "Report the real value on a mismatch")
    try expectEqual(sync.update, .failed, "Report a rejected change")
    try expect(sync.set(7200, now: later), "Allow retry")
    _ = sync.sent(at: later)
    let afterRetry = later.advanced(by: .seconds(4))
    try expectEqual(sync.sent(at: afterRetry), query, "Never replay a timed-out write")
    sync.receive(.timer(.sleep, seconds: 7200), now: afterRetry)
    try expectEqual(sync.update, nil, "A matching read verifies a lost acknowledgement")
    try expectEqual(sync.seconds, 7200, "Show the verified timer")
    try expect(sync.set(0, now: afterRetry), "Queue another change")
    try expectEqual(sync.sent(at: afterRetry.advanced(by: .seconds(4))), nil, "Drop an expired unsent write")
    try expectEqual(sync.update, .failed, "Report Bluetooth backpressure")
    try expectEqual(sync.seconds, 7200, "Keep the previous confirmed value")
}

func testTimerReadTimeout() throws {
    let now = ContinuousClock.now
    var sync = D100HTimerSync(.standby, now: now)
    _ = sync.sent(at: now)
    try expectEqual(sync.sent(at: now.advanced(by: .seconds(4))), D100HProtocol.Command.readTimer(.standby).packet,
                    "Retry a missing initial read")
    try expectEqual(sync.sent(at: now.advanced(by: .seconds(8))), nil, "Stop after a bounded retry")
    try expectEqual(sync.update, .failed, "Mark an unavailable timer")
    try expect(!sync.set(180, now: now.advanced(by: .seconds(9))), "Never write a timer without a working read")
}
