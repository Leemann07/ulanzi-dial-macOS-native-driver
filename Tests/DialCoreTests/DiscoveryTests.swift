import Foundation

func testDiscoveryBackoff() throws {
    var discovery = D100HDiscovery()
    var now = ContinuousClock.now
    for spacing in [8, 16, 30, 60, 60, 60] {
        let stop = now + .seconds(3)
        let next = now + .seconds(spacing)
        try expectEqual(discovery.advance(at: now), .scan(until: stop), "Open a three-second fallback window")
        try expectEqual(discovery.advance(at: stop), .wait(until: next), "Sleep until the next search")
        now = next
    }
    discovery.restart()
    try expectEqual(discovery.advance(at: now), .scan(until: now + .seconds(3)), "Restart immediately on foreground request")
    try expectEqual(discovery.advance(at: now + .seconds(3)), .wait(until: now + .seconds(8)), "Restore fast cadence")
}

func testDiscoveryRecovery() throws {
    var discovery = D100HDiscovery()
    let now = ContinuousClock.now
    let known = UUID(), replacement = UUID()
    _ = discovery.advance(at: now)
    try expect(!discovery.canConnect(known, pending: known, at: now), "Never duplicate a pending connection")
    try expect(discovery.canConnect(replacement, pending: known, at: now), "A stale identity must not block replacement")
    discovery.failed(known, at: now, interruptedScan: false)
    try expect(!discovery.canConnect(known, pending: nil, at: now), "Suppress an immediate retry after a failure")
    try expect(discovery.canConnect(replacement, pending: nil, at: now), "Keep other dials eligible")
    try expectEqual(discovery.advance(at: now + .seconds(1)), .wait(until: now + .seconds(8)), "Keep backoff on a failed probe")
    try expect(discovery.canConnect(known, pending: nil, at: now + .seconds(3)), "Allow retries after cooldown")
    let wake = now + .seconds(120)
    try expectEqual(discovery.advance(at: wake), .scan(until: wake + .seconds(3)), "Never replay missed scan windows")
    try expectEqual(discovery.advance(at: wake + .seconds(3)), .wait(until: wake + .seconds(16)), "Schedule from wake time")
}

func testFailedPairedDial() throws {
    var discovery = D100HDiscovery()
    let now = ContinuousClock.now
    let unresponsive = UUID(), replacement = UUID()
    _ = discovery.advance(at: now)
    discovery.failed(unresponsive, at: now + .seconds(1), interruptedScan: true)
    let next = now + .seconds(8)
    try expectEqual(discovery.advance(at: next), .scan(until: next + .seconds(3)), "Keep a fallback window")
    try expect(!discovery.canConnect(unresponsive, pending: nil, at: next), "A failed paired dial cannot monopolize discovery")
    try expect(discovery.canConnect(replacement, pending: nil, at: next), "Probe a replacement dial")
    discovery.restart()
    try expect(discovery.canConnect(unresponsive, pending: nil, at: next), "Allow an explicit restart to retry immediately")
}

func testNameOnlyDiscovery() throws {
    for name in ["UlanziDial", "Ulanzi D100H Dial", "D100H", "Dial Lite", "Kehwin Dial Lite"] {
        try expect(D100HDiscovery.isDialName(name), "Recognize \(name) without a vendor UUID")
    }
    try expect(!D100HDiscovery.isDialName(nil), "Ignore unnamed devices without the vendor service")
    try expect(!D100HDiscovery.isDialName("Other Dial"), "Ignore unrelated peripherals")
}
