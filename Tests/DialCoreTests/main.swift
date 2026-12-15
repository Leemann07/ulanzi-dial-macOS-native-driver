runTests("Dial protocol and scroll motion", [
    ("Matches the recorded heartbeat exchange", testHeartbeat),
    ("Decodes all twelve controls and button phases", testControlReports),
    ("Encodes commands as unnumbered 64-byte USB reports", testUSBCommands),
    ("Reads USB heartbeat, settings, status and events", testUSBReplies),
    ("Distinguishes battery query fields from compact notices", testUSBBatteryQuery),
    ("Rejects malformed and cross-transport USB reports", testUSBInvalidReports),
    ("Decodes device information and operates its queries", testDeviceInformation),
    ("Writes haptics settings and distinguishes acknowledgements from reads", testHapticsWrites),
    ("Reads, sets and disables standby and sleep timers", testTimerSettings),
    ("Verifies timer changes against independent reads", testTimerVerification),
    ("Recovers lost timer acknowledgements without replaying writes", testTimerRecovery),
    ("Bounds timer retries when the device does not reply", testTimerReadTimeout),
    ("Rejects truncated, oversized and invalid reports", testInvalidReports),
    ("Limits hold support to physical buttons", testHoldSupport),
    ("Drains queued detents without losing distance", testQueuedDetents),
    ("Caps backlog and frame delta after a stall", testScrollStall),
])

await runAsyncTests("D100H connections", [
    ("Prefers an attached USB dial without starting Bluetooth", testWiredStartup),
    ("Switches input only once USB responds and falls back on removal", testTransportHandoff),
    ("Preserves Bluetooth while probing and handles a silent wired link", testUSBRecovery),
    ("Drops pending writes when a different connection takes over", testInterruptedSettings),
    ("Verifies USB timer writes and haptics on the active link", testUSBSettings),
])
