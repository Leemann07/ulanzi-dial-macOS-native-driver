runTests("Virtual shuttle settings and archives", [
    ("Inherits, disables, and overrides virtual shuttle settings", testVirtualShuttleInheritance),
    ("Selects the saved overlay appearance and falls back when glass is unavailable", testVirtualShuttleOverlayAppearanceFallback),
    ("Applies zone repeat rates and keeps transitions one-shot", testVirtualShuttleRepeatOptions),
    ("Dial toggle reserves clicks and preserves other physical combinations", testVirtualShuttleDialToggleReservations),
    ("Validates and round-trips version-three archives", testVirtualShuttleArchiveVersion),
    ("Round-trips dial toggle in defaults and profile exports", testVirtualShuttleDialToggleArchive),
    ("Snapshots a scoped profile’s inherited virtual controls", testVirtualShuttleScopedArchiveSnapshot),
    ("Follows and remaps virtual control references", testVirtualShuttleArchiveRemap),
    ("Preserves a configured virtual shuttle when merging older defaults", testVirtualShuttleMergingLegacyDefaults),
])
