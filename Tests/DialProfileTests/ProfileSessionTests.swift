import Foundation

private func application(_ id: String, _ name: String) throws -> ApplicationTarget {
    let data = try JSONSerialization.data(withJSONObject: ["id": id, "name": name, "path": "/Applications/\(name).app"])
    return try JSONDecoder().decode(ApplicationTarget.self, from: data)
}

private struct ProfileFixture {
    let safari: ApplicationTarget
    let preview: ApplicationTarget
    let safariApp = ProfileApplication(pid: 10, bundleID: "com.apple.safari", name: "Safari")
    let previewApp = ProfileApplication(pid: 20, bundleID: "com.apple.Preview", name: "Preview")

    init() throws {
        safari = try application("com.apple.Safari", "Safari")
        preview = try application("com.apple.Preview", "Preview")
    }

    var mappings: DialMappings {
        DialMappings(profiles: [
            DialProfile(application: safari, name: "Reading"),
            DialProfile(application: safari, name: "Review", identifier: "review"),
            DialProfile(application: nil, name: "Manual", identifier: "manual"),
            DialProfile(application: preview, name: "Preview")
        ])
    }
}

func testAvailableProfileCycling() throws {
    let fixture = try ProfileFixture()
    let safari = fixture.safari
    let safariApp = fixture.safariApp
    let mappings = fixture.mappings
    var session = ProfileSession()

    try expect(session.active(in: mappings) == ActiveDialProfile())
    try expect(!session.select(.profile("manual"), in: mappings))
    session.observe(safariApp)
    try expect(session.active(in: mappings) == ActiveDialProfile(id: safari.id, name: "Reading", application: safariApp))
    try expect(session.select(.next, in: mappings))
    try expect(session.active(in: mappings).id == "review")
    try expect(session.select(.previous, in: mappings))
    try expect(session.active(in: mappings).id == safari.id)
    try expect(session.active(in: mappings).isManual)
    try expect(session.select(.previous, in: mappings))
    try expect(session.active(in: mappings).id == "manual")
    try expect(!session.select(.profile("missing"), in: mappings))
}

func testAppOnlyCycling() throws {
    let fixture = try ProfileFixture()
    let safari = fixture.safari
    let safariApp = fixture.safariApp
    let preview = fixture.preview
    let previewApp = fixture.previewApp
    let mappings = fixture.mappings
    var appOnly = ProfileSession()
    appOnly.observe(safariApp)
    try expect(appOnly.select(.previousForApp, in: mappings))
    try expect(appOnly.active(in: mappings).id == "review")
    try expect(appOnly.select(.nextForApp, in: mappings))
    try expect(appOnly.active(in: mappings).id == safari.id, "App-only cycling wraps past manual profiles")
    appOnly.observe(previewApp)
    try expect(!appOnly.select(.nextForApp, in: mappings), "A single app profile leaves nothing to cycle")
    try expect(appOnly.active(in: mappings).id == preview.id)
}

func testEditActiveManualProfile() throws {
    let fixture = try ProfileFixture()
    let safariApp = fixture.safariApp
    let previewApp = fixture.previewApp
    var mappings = fixture.mappings
    var session = ProfileSession()
    session.observe(safariApp)
    try expect(session.select(.profile("manual"), in: mappings), "Select the manual profile")
    // Mapping edits while Settings has focus use the last observed external application.
    mappings.profiles[2].name = "Manual Editing"
    try expect(session.active(in: mappings).name == "Manual Editing")
    try expect(session.active(in: mappings).application == safariApp)
    session.forget(previewApp.pid)
    try expect(session.active(in: mappings).id == "manual")
}

func testAutomaticProfileDefault() throws {
    let fixture = try ProfileFixture()
    let safariApp = fixture.safariApp
    var mappings = fixture.mappings
    var session = ProfileSession()
    session.observe(safariApp)
    try expect(session.select(.profile("manual"), in: mappings), "Select the manual profile")
    var appOnly = ProfileSession()
    // Preferred automatic profiles can change without replacing an in-session choice.
    let originalOrder = mappings.profiles.map(\.id)
    try expect(mappings.preferProfile("review"))
    try expect(mappings.automaticProfile(for: safariApp.bundleID) == "review")
    try expect(mappings.profiles.map(\.id) == originalOrder)
    try expect(mappings.defaultProfiles == ["com.apple.safari": "review"])
    try expect(!mappings.preferProfile("review"))
    try expect(!mappings.preferProfile("manual"))
    try expect(session.active(in: mappings).id == "manual")
    try expect(session.select(.automatic, in: mappings))
    try expect(session.active(in: mappings).id == "review")
    try expect(!session.active(in: mappings).isManual)
    appOnly.observe(safariApp)
    try expect(appOnly.select(.profile("manual"), in: mappings))
    try expect(appOnly.select(.nextForApp, in: mappings))
    try expect(appOnly.active(in: mappings).id == "review", "App-only cycling returns to the current app's default")
}

func testUnavailableProfileDefault() throws {
    let fixture = try ProfileFixture()
    let safari = fixture.safari
    let safariApp = fixture.safariApp
    var mappings = fixture.mappings
    try expect(mappings.preferProfile("review"), "Prefer the alternate profile")
    var missingDefault = mappings
    missingDefault.profiles.removeAll { $0.id == "review" }
    try expect(missingDefault.automaticProfile(for: safariApp.bundleID) == safari.id)
    missingDefault.pruneInvalidDefaultProfiles()
    try expect(missingDefault.defaultProfiles == nil)
}

func testSessionReconciliation() throws {
    let fixture = try ProfileFixture()
    let safariApp = fixture.safariApp
    let preview = fixture.preview
    let previewApp = fixture.previewApp
    var mappings = fixture.mappings
    var session = ProfileSession()
    session.observe(safariApp)
    try expect(mappings.preferProfile("review"), "Prefer the alternate profile")
    try expect(session.select(.profile("manual"), in: mappings))
    session.observe(previewApp)
    try expect(session.active(in: mappings).id == preview.id)
    session.observe(safariApp)
    try expect(session.active(in: mappings).id == "review")
    try expect(session.select(.profile("manual"), in: mappings))
    mappings.profiles.removeAll { $0.id == "manual" }
    session.reconcile(in: mappings)
    try expect(session.active(in: mappings).id == "review")
    try expect(!session.active(in: mappings).isManual)

    session.forget(safariApp.pid)
    try expect(session.active(in: mappings) == ActiveDialProfile())
}

func testMenuManualProfileFollowsAppChanges() throws {
    let fixture = try ProfileFixture()
    var mappings = fixture.mappings
    var session = ProfileSession()
    session.observe(fixture.safariApp)
    try expect(!session.selectManualProfile("review", in: mappings), "Reject profiles bound to an app")
    try expect(session.selectManualProfile("manual", in: mappings))
    try expect(!session.selectManualProfile("manual", in: mappings), "Selecting the same manual profile has no effect")

    session.observe(fixture.previewApp)
    try expectEqual(session.active(in: mappings).id, "manual", "Keep the manual profile active when the app changes")
    try expectEqual(session.active(in: mappings).application, fixture.previewApp, "Keep tracking the current app")
    session.forget(fixture.previewApp.pid)
    try expectEqual(session.active(in: mappings).id, "manual", "Keep the manual selection if the app quits")

    session.observe(fixture.safariApp)
    try expect(mappings.preferProfile("review"))
    try expect(session.select(.automatic, in: mappings))
    try expectEqual(session.active(in: mappings).id, "review", "Resume the current app's preferred profile")
    try expect(!session.active(in: mappings).isManual)

    session.forget(fixture.safariApp.pid)
    try expect(session.selectManualProfile("manual", in: mappings), "Allow menu selection without a known app")
    try expect(session.select(.automatic, in: mappings), "Allow returning to automatic without a known app")
    try expectEqual(session.active(in: mappings).id, nil, "Return to All Applications")
}

func testMenuManualProfileReconciliation() throws {
    let fixture = try ProfileFixture()
    var mappings = fixture.mappings
    var session = ProfileSession()
    session.observe(fixture.safariApp)
    try expect(session.selectManualProfile("manual", in: mappings))

    mappings.profiles[2].name = "Editing"
    session.reconcile(in: mappings)
    try expectEqual(session.active(in: mappings).name, "Editing", "Renaming a profile keeps it active")
    mappings.profiles[2].application = fixture.preview
    session.reconcile(in: mappings)
    try expectEqual(session.manualProfileID, nil, "Rebinding ends the manual selection")
    try expect(!session.selectManualProfile("manual", in: mappings), "Reject a stale menu choice for the rebound profile")
    try expectEqual(session.active(in: mappings).id, fixture.safari.id, "Restore the current app profile")

    mappings.profiles[2].application = nil
    try expect(session.selectManualProfile("manual", in: mappings))
    try expect(session.select(.profile("review"), in: mappings), "An explicit app profile choice ends manual mode")
    try expectEqual(session.manualProfileID, nil, "Keep the new choice scoped to the app")
    try expect(session.selectManualProfile("manual", in: mappings))
    mappings.profiles.removeAll { $0.id == "manual" }
    session.reconcile(in: mappings)
    try expect(!session.selectManualProfile("manual", in: mappings), "Reject a stale menu choice for the deleted profile")
    try expectEqual(session.active(in: mappings).id, fixture.safari.id, "Deleting the manual profile restores automatic selection")
}

func testFallbackApplicationIdentity() throws {
    let fixture = try ProfileFixture()
    let mappings = fixture.mappings
    var session = ProfileSession()
    let firstEditor = ProfileApplication(pid: 30, bundleID: "org.example.first-editor", name: "Editor")
    let secondEditor = ProfileApplication(pid: 40, bundleID: "org.example.second-editor", name: "Editor")
    session.observe(firstEditor)
    let firstFallback = session.active(in: mappings)
    session.observe(secondEditor)
    let secondFallback = session.active(in: mappings)
    try expect(firstFallback.id == nil && secondFallback.id == nil)
    try expect(firstFallback != secondFallback && secondFallback.application == secondEditor)
}

func testMenuApplicationProfileSelection() throws {
    let fixture = try ProfileFixture()
    let mappings = fixture.mappings
    let safari = fixture.safariApp
    var session = ProfileSession()
    session.observe(safari)

    try expect(!session.selectApplicationProfile(fixture.safari.id, for: safari, in: mappings),
               "Selecting an already-active automatic profile leaves automatic selection on")
    try expect(!session.selectApplicationProfile("manual", for: safari, in: mappings), "Skip profiles outside the current app")
    try expect(session.selectApplicationProfile("review", for: safari, in: mappings))
    try expectEqual(session.active(in: mappings).id, "review", "Apply the app's alternate profile immediately")
    try expectEqual(session.manualProfileID, nil, "Keep the override scoped to the app")
    try expect(session.select(.automatic, in: mappings))
    try expectEqual(session.active(in: mappings).id, fixture.safari.id, "Resume the app's automatic profile")

    try expect(session.selectApplicationProfile("review", for: safari, in: mappings))
    session.observe(fixture.previewApp)
    try expect(!session.selectApplicationProfile("review", for: safari, in: mappings), "Ignore a menu item for a previous app")
    try expectEqual(session.active(in: mappings).id, fixture.preview.id, "Follow the new app automatically")

    let relaunched = ProfileApplication(pid: safari.pid + 1, bundleID: safari.bundleID, name: safari.name)
    session.observe(relaunched)
    try expect(!session.selectApplicationProfile("review", for: safari, in: mappings), "Ignore a menu item from a previous process")
    var changed = mappings
    changed.profiles[1].application = fixture.preview
    try expect(!session.selectApplicationProfile("review", for: relaunched, in: changed), "Ignore a rebound menu item")
    try expect(session.selectManualProfile("manual", in: mappings))
    try expect(session.selectApplicationProfile("review", for: relaunched, in: mappings))
    try expectEqual(session.manualProfileID, nil, "Selecting an app profile ends manual mode")
}
