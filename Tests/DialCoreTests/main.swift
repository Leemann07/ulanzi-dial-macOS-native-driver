runTests("Dial protocol and scroll motion", [
    ("Matches the recorded heartbeat exchange", testHeartbeat),
    ("Decodes all twelve controls and button phases", testControlReports),
    ("Decodes device information and operates its queries", testDeviceInformation),
    ("Writes haptics settings and distinguishes acknowledgements from reads", testHapticsWrites),
    ("Rejects truncated, oversized and invalid reports", testInvalidReports),
    ("Limits hold support to physical buttons", testHoldSupport),
    ("Drains queued detents without losing distance", testQueuedDetents),
    ("Caps backlog and frame delta after a stall", testScrollStall),
])
