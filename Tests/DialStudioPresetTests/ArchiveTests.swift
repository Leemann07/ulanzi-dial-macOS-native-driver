import Foundation

private let studioHeader = Data("#Version: 2\n".utf8)

private func withTemporaryArchive(_ test: (URL) throws -> Void) throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: directory) }
    try test(directory)
}

private func zip(in directory: URL, members: [String: Data]) throws -> URL {
    let contents = directory.appendingPathComponent("contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: false)
    for (path, data) in members {
        let member = contents.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: member.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: member)
    }

    let archive = directory.appendingPathComponent("preset.zip")
    let process = Process()
    process.currentDirectoryURL = contents
    process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    process.arguments = ["-q", archive.path] + members.keys.sorted()
    try process.run()
    process.waitUntilExit()
    try expectEqual(process.terminationStatus, 0, "Create a ZIP fixture with the requested members")
    return archive
}

func testFramedAndPlainArchives() throws {
    try withTemporaryArchive { directory in
        let framed = try UlanziPresetArchive.read(stockPresetURL)
        let bytes = try Data(contentsOf: stockPresetURL)
        try expect(bytes.starts(with: studioHeader), "The stock fixture has a Studio header")
        let plainURL = directory.appendingPathComponent("Studio [preset].zip")
        try bytes.dropFirst(studioHeader.count).write(to: plainURL)
        let plain = try UlanziPresetArchive.read(plainURL)
        try expectEqual(plain.profileManifest, framed.profileManifest, "Profile manifest survives each archive framing")
        try expectEqual(plain.pageManifest, framed.pageManifest, "Page manifest survives each archive framing")
    }
}

func testTruncatedArchive() throws {
    try withTemporaryArchive { directory in
        let invalidURL = directory.appendingPathComponent("Truncated.ulanziDeckProfile")
        let bytes = try Data(contentsOf: stockPresetURL)
        try bytes.prefix(studioHeader.count + 4).write(to: invalidURL)
        do {
            _ = try UlanziPresetArchive.read(invalidURL)
            try fail("A truncated ZIP must be rejected")
        } catch UlanziPresetArchive.Failure.invalidArchive {}
    }
}

func testMultipageArchive() throws {
    try withTemporaryArchive { directory in
        let manifest = Data("{}".utf8)
        let archive = try zip(in: directory, members: ["manifest.json": manifest,
            "Profiles/first/manifest.json": manifest, "Profiles/second/manifest.json": manifest])
        do {
            _ = try UlanziPresetArchive.read(archive)
            try fail("A multipage preset must be rejected")
        } catch UlanziPresetArchive.Failure.unsupportedLayout {}
    }
}

func testArchiveTraversal() throws {
    try withTemporaryArchive { directory in
        let archive = try zip(in: directory, members: ["../manifest.json": Data("{}".utf8)])
        do {
            _ = try UlanziPresetArchive.read(archive)
            try fail("A traversal manifest must be rejected")
        } catch UlanziPresetArchive.Failure.invalidArchive {}
    }
}

func testOversizedManifest() throws {
    try withTemporaryArchive { directory in
        let oversized = Data(repeating: 0x20, count: DialSettingsArchive.maximumFileBytes + 1)
        let archive = try zip(in: directory, members: ["manifest.json": oversized])
        do {
            _ = try UlanziPresetArchive.read(archive)
            try fail("The manifest size limit must apply after decompression")
        } catch UlanziPresetArchive.Failure.tooLarge {}
    }
}
