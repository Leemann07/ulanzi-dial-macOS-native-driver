func testSidebarProfileRange() throws {
    let order = ["after-effects", "audition", "lightroom", "premiere", "3d-preview"]
    var selection = ProfileSidebarSelection(primaryID: "lightroom")

    selection.click("3d-preview", extending: true, toggling: false, order: order)
    try expect(selection.ids == ["lightroom", "premiere", "3d-preview"], "Include every visible row across groups")
    try expect(selection.primaryID == "3d-preview", "The clicked row is the primary selection")

    selection.click("audition", extending: true, toggling: false, order: order)
    try expect(selection.ids == ["audition", "lightroom"], "A new range keeps the original anchor")
    try expect(selection.primaryID == "audition", "The primary follows the new range endpoint")
}

func testSidebarProfileToggle() throws {
    let order = ["after-effects", "audition", "lightroom", "premiere", "3d-preview"]
    var selection = ProfileSidebarSelection(primaryID: "after-effects")

    selection.click("lightroom", extending: false, toggling: true, order: order)
    try expect(selection.ids == ["after-effects", "lightroom"], "Command-click adds one row")
    selection.click("3d-preview", extending: true, toggling: true, order: order)
    try expect(selection.ids == ["after-effects", "lightroom", "premiere", "3d-preview"],
               "Command–Shift-click adds the range to the existing selection")
    try expect(selection.primaryID == "3d-preview", "The added range ends on the clicked row")

    selection.click("3d-preview", extending: false, toggling: true, order: order)
    try expect(selection.ids == ["after-effects", "lightroom", "premiere"], "Command-click removes a selected row")
    try expect(selection.primaryID == "after-effects", "Removing the primary selects the first remaining profile")
}

func testSidebarProfileVisibility() throws {
    var selection = ProfileSidebarSelection(primaryID: "lightroom")
    selection.click("after-effects", extending: true, toggling: false,
                    order: ["after-effects", "audition", "lightroom", "premiere"])

    let visible = ["audition", "premiere"]
    selection.retainVisible(visible)
    try expect(selection.ids == ["audition"], "Hidden profiles must leave the selection")
    try expect(selection.primaryID == "audition", "A remaining visible row becomes primary")
    selection.click("premiere", extending: true, toggling: false, order: visible)
    try expect(selection.ids == ["audition", "premiere"], "The new range starts from a visible profile")
}

func testSidebarProfileFallback() throws {
    var selection = ProfileSidebarSelection(primaryID: "after-effects")
    selection.click("lightroom", extending: false, toggling: true, order: ["after-effects", "lightroom"])
    selection.select(nil)
    try expect(selection.ids.isEmpty && selection.primaryID == nil, "All Applications has no deletable profile ID")

    selection.click("hidden", extending: false, toggling: false, order: ["lightroom"])
    try expect(selection.ids.isEmpty && selection.primaryID == nil, "Hidden rows cannot be selected")
    selection.click("lightroom", extending: true, toggling: false, order: ["lightroom"])
    try expect(selection.ids == ["lightroom"] && selection.primaryID == "lightroom",
               "Shift-click selects a single row when selection has no anchor")
    selection.click("lightroom", extending: false, toggling: true, order: ["lightroom"])
    try expect(selection.ids.isEmpty && selection.primaryID == nil, "Removing the last row returns to All Applications")
}
