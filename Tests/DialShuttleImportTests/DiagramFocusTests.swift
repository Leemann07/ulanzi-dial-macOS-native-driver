private func reviewProfile(_ id: String?, mappedTo destination: D100HControl) -> ShuttleSettingsImport.ProfilePreview {
    ShuttleSettingsImport.ProfilePreview(id: id, name: "Editing", applicationBundleID: nil, rows: [
        .init(source: "Button 1", sourceControl: .button(1), destination: destination, action: .media(.mute)),
    ], issues: [])
}

func testShuttleDiagramFollowsXpressRemap() throws {
    let lower = reviewProfile("editing", mappedTo: .lowerLeft)
    let focus = ShuttleImportFocus(selecting: .dial(.lowerLeft), in: lower)
    let before = ShuttleImportFocus.review(focus, in: [lower])
    try expect(before.shuttle == .button(1) && before.dial == .lowerLeft, "A click in the Dial drawing selects Shuttle Button 1")

    let remapped = reviewProfile("editing", mappedTo: .upperLeft)
    let after = ShuttleImportFocus.review(focus, in: [remapped])
    try expect(after.shuttle == .button(1) && after.dial == .upperLeft, "The highlight follows the current destination after remapping")
    try expect(after.row?.destination == .upperLeft, "The same row is selected in the review list")
}

func testShuttleDiagramUnmappedAndRemovedProfile() throws {
    let first = reviewProfile("original", mappedTo: .lowerLeft)
    let unmapped = ShuttleImportFocus(selecting: .shuttle(.button(5)), in: first)
    let review = ShuttleImportFocus.review(unmapped, in: [first])
    try expect(review.shuttle == .button(5) && review.dial == nil && review.row == nil,
               "An unassigned source button highlights only itself")

    let fallback = reviewProfile(nil, mappedTo: .upperLeft)
    let afterRemoval = ShuttleImportFocus.review(unmapped, in: [fallback])
    try expect(afterRemoval.profile?.name == fallback.name && afterRemoval.shuttle == nil && afterRemoval.row == nil,
               "Removing the selected profile clears its focus and shows the next review")

    let manual = ShuttleImportFocus(selecting: .shuttle(.button(1)), in: fallback)
    let inDefaults = ShuttleImportFocus.review(manual, in: [first, fallback])
    try expect(inDefaults.profile?.id == nil && inDefaults.dial == .upperLeft,
               "The manual All Applications preview has its own focus even though it has no source profile ID")
}

func testShuttleDiagramVirtualDetentFocus() throws {
    var profile = reviewProfile("editing", mappedTo: .lowerLeft)
    profile.virtualRows = [
        .init(source: "Shuttle Right 2", sourceControl: .ring(1), destination: .zone(2), binding: .init()),
    ]
    let source = ShuttleImportFocus(selecting: .shuttle(.ring(1)), in: profile)
    let fromSource = ShuttleImportFocus.review(source, in: [profile])
    try expect(fromSource.virtual == .zone(2), "The Shuttle ring highlights the matching D100H detent")

    let destination = ShuttleImportFocus(selecting: .virtual(.zone(2)), in: profile)
    let fromDestination = ShuttleImportFocus.review(destination, in: [profile])
    try expect(fromDestination.shuttle == .ring(1) && fromDestination.virtualRow?.destination == .zone(2),
               "Clicking a mapped D100H detent selects its source and reveals the review row")

    let unmapped = ShuttleImportFocus(selecting: .virtual(.zone(-2)), in: profile)
    let fromUnmapped = ShuttleImportFocus.review(unmapped, in: [profile])
    try expect(fromUnmapped.virtual == .zone(-2) && fromUnmapped.virtualRow == nil && fromUnmapped.shuttle == nil,
               "An unmapped D100H detent highlights only itself")
}
