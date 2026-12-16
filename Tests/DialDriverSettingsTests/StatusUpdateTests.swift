import Foundation

func testStatusSubscription() throws {
    let publisher = DriverStatusPublisher()
    var checks = 0
    try expect(!publisher.markChanged(now: 1), "No broadcasts before a Settings request")
    publisher.acknowledge(now: 2) { checks += 1 }
    try expect(publisher.markChanged(now: 2.01), "Deliver the first change")
    try expect(!publisher.markChanged(now: 2.02), "Coalesce additional events before the read")
    try expect(publisher.markChanged(now: 2.12), "A dropped hint cannot suppress a later input")
    publisher.acknowledge(now: 2.13) { checks += 1 }
    try expectEqual(checks, 1, "Busy snapshots do not poll Accessibility per frame")
    try expect(publisher.markChanged(now: 2.14), "A read arms the next notification")
    publisher.acknowledge(now: 4) { checks += 1 }
    try expectEqual(checks, 2, "Visible Settings keeps Accessibility current")
    try expect(!publisher.markChanged(now: 9), "No more notifications after Settings stops reading")
    publisher.acknowledge(now: 12) { checks += 1 }
    try expect(publisher.markChanged(now: 12.1), "Reopening resumes updates")
    let old = try JSONDecoder().decode(DriverResponse.self, from: Data("{}".utf8))
    try expect(old.nextStatusCheck == nil, "Older driver replies keep legacy polling")
    let data = try JSONEncoder().encode(DriverResponse(nextStatusCheck: 0.16))
    let reply = try JSONDecoder().decode(DriverResponse.self, from: data)
    try expectEqual(reply.nextStatusCheck, 0.16, "The next live deadline survives IPC")
}

func testSettingsVisibility() throws {
    let monitor = SettingsStatusMonitor()
    var refreshes = 0
    monitor.start(visible: false) { refreshes += 1 }
    defer { monitor.stop() }
    monitor.setVisible(true)
    monitor.setVisible(true)
    try expectEqual(refreshes, 1, "One immediate refresh on showing the window")
    monitor.setVisible(false)
    monitor.received(nil)
    monitor.setVisible(true)
    try expectEqual(refreshes, 2, "Restore even when the last request failed")
    monitor.stop()
    monitor.setVisible(false)
    monitor.setVisible(true)
    try expectEqual(refreshes, 2, "No requests after shutdown")
}

func testHighlightDeadlines() throws {
    var pulses = ActivityPulses<Int>()
    try expectEqual(pulses.nextCheck(at: 0), 2, "Use the slow fallback while idle")
    pulses.flash(1, for: 0.16, now: 0)
    pulses.flash(2, now: 0)
    try expectEqual(pulses.nextCheck(at: 0), 0.16, "Wake on the first expiry")
    pulses.flash(1, for: 0.16, now: 0.12)
    try expect(pulses.expire(at: 0.16).isEmpty, "A newer turn extends the same highlight")
    try expectEqual(pulses.expire(at: 0.24), [2], "Expire other controls independently")
    pulses.cancel(1)
    try expect(pulses.expire(at: 1).isEmpty, "Disconnect discards the old deadline")
    try expectEqual(pulses.nextCheck(at: 1), 2, "No outstanding highlight timer")
}
