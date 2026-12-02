let tests: [(String, () throws -> Void)] = [
    ("A disabled shuttle leaves dial and side button input alone", testDisabled),
    ("Each side clutch consumes its own events and returns to center on release", testSideClutches),
    ("Saturates at both edges without repeating movement", testZoneBounds),
    ("An exact return transition takes priority over the crossed edges", testTransitionOrder),
    ("Continuous detents select the longest assigned transition at each arrival", testSweepPrefersLongestAssignedTransition),
    ("A pause or reversal starts a new sweep", testSweepResetsOnPauseAndReversal),
    ("Returning to center keeps exact and crossed-edge behavior", testShuttleReturnDoesNotInheritSweepOrigins),
    ("Every directed transition can be inferred with each activation mode", testEveryDirectedTransitionCanBeInferred),
    ("Returning manually to center avoids duplicate output on release", testManualCenter),
    ("A fresh knob turn extends the idle deadline and ordinary turns return to center", testKnobTimeout),
    ("A dial click toggles the shuttle and preserves its position while idle", testDialToggleClickAndRotation),
    ("Cancelling or changing activation clears a toggled shuttle", testDialToggleContextReset),
    ("A context change cancels the held side clutch without a center action", testSilentCancellation),
    ("Continuous scroll preserves velocity and fractional pixel distance", testContinuousScroll),
]
runTests("Virtual shuttle runtime", tests)
