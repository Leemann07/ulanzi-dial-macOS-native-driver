runTests("Dial button gestures", [
    ("Legacy button and dial-click events pass through", testLegacyGestureBehavior),
    ("Single press dispatches once after the double-press window", testDeferredSinglePress),
    ("Double press suppresses singles and long press", testDoublePress),
    ("Long and short presses dispatch at their own thresholds", testLongPress),
    ("Button-turn chord supersedes a hold while preserving other turns", testChords),
    ("Most recent eligible button wins until released", testMultipleHeldButtons),
    ("Legacy mappings export a version-one archive", testLegacyGestureArchive),
    ("Overrides disable inherited gestures and reset restores them", testGestureInheritance),
    ("Exports inherited gesture dependencies and remaps collisions", testGestureArchiveMerge),
    ("Clears dangling gesture links and rejects unsupported triggers", testGestureArchiveValidation),
    ("Orders simultaneous hold and single-press deadlines", testConcurrentDeadlines),
    ("A press at the deadline starts a separate single", testDoublePressDeadlineBoundary),
])
