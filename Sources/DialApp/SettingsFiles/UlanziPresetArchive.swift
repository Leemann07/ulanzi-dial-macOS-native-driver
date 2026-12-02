import Foundation

struct UlanziPresetArchive {
    let profileManifest: Data
    let pageManifest: Data?

    private static let archiveLimit = 64 * 1024 * 1024
    private static let listingLimit = 256 * 1024
    private static let studioHeader = Data("#Version: 2\n".utf8)
    private static let zipSignature = Data([0x50, 0x4b, 0x03, 0x04])

    static func read(_ url: URL) throws -> Self {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, values.isRegularFile == true, let size = values.fileSize else {
            throw Failure.invalidArchive
        }
        guard size <= archiveLimit else { throw Failure.tooLarge }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let prefix = try handle.read(upToCount: studioHeader.count + zipSignature.count) ?? Data()
        let offset: Int
        if prefix.starts(with: zipSignature) {
            offset = 0
        } else if prefix.starts(with: studioHeader), prefix.dropFirst(studioHeader.count).starts(with: zipSignature) {
            offset = studioHeader.count
        } else {
            throw Failure.invalidArchive
        }

        // Give Info-ZIP a stable local copy, without the Studio header outside the ZIP.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let zipURL = directory.appendingPathComponent("Preset.zip")
        try copyZIP(from: handle, offset: offset, to: zipURL)
        return try readZIP(zipURL)
    }

    private static func copyZIP(from handle: FileHandle, offset: Int, to url: URL) throws {
        try handle.seek(toOffset: UInt64(offset))
        try Data().write(to: url)
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        var bytes = offset
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            bytes += chunk.count
            guard bytes <= archiveLimit else { throw Failure.tooLarge }
            try output.write(contentsOf: chunk)
        }
    }

    private static func readZIP(_ url: URL) throws -> Self {
        let listing = try unzip(["-Z1", url.path], limit: listingLimit)
        guard let names = String(data: listing, encoding: .utf8) else { throw Failure.invalidArchive }
        let manifests = names.split(separator: "\n").map(String.init).filter {
            $0 == "manifest.json" || $0.hasSuffix("/manifest.json")
        }.filter { !$0.hasPrefix("__MACOSX/") }
        guard !manifests.isEmpty, Set(manifests).count == manifests.count, manifests.allSatisfy(safeManifestName) else {
            throw Failure.invalidArchive
        }

        let leastDepth = manifests.map { $0.split(separator: "/").count }.min()
        let roots = manifests.filter { $0.split(separator: "/").count == leastDepth }
        guard roots.count == 1, let root = roots.first else { throw Failure.unsupportedLayout }
        let prefix = String(root.dropLast("manifest.json".count)) + "Profiles/"
        let nested = manifests.filter { $0 != root }
        guard nested.count <= 1, nested.allSatisfy({
            $0.hasPrefix(prefix) && $0.dropFirst(prefix.count).split(separator: "/").count == 2
        }) else {
            throw Failure.unsupportedLayout
        }

        let profile = try readManifest(root, from: url)
        let page = try nested.first.map { try readManifest($0, from: url) }
        return Self(profileManifest: profile, pageManifest: page)
    }

    private static func safeManifestName(_ name: String) -> Bool {
        // Info-ZIP accepts wildcard patterns for entry names. Send a single literal member.
        guard !name.hasPrefix("-"), !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !name.contains(where: { "\\*?[]".contains($0) }) else { return false }
        return name.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func readManifest(_ name: String, from url: URL) throws -> Data {
        try unzip(["-p", url.path, name], limit: DialSettingsArchive.maximumFileBytes)
    }

    private static func unzip(_ arguments: [String], limit: Int) throws -> Data {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        process.environment = ["LC_ALL": "en_US.UTF-8"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = output
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            try? output.fileHandleForReading.close()
            process.waitUntilExit()
        }

        var result = Data()
        while let chunk = try output.fileHandleForReading.read(upToCount: min(64 * 1024, limit + 1 - result.count)),
              !chunk.isEmpty {
            try Task.checkCancellation()
            result.append(chunk)
            guard result.count <= limit else { throw Failure.tooLarge }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.invalidArchive }
        return result
    }

    enum Failure: LocalizedError {
        case invalidArchive
        case tooLarge
        case unsupportedLayout

        var errorDescription: String? {
            switch self {
            case .invalidArchive: String(localized: "Choose an exported Ulanzi Studio D100H preset in .ulanziDeckProfile or ZIP format.")
            case .tooLarge: String(localized: "The Ulanzi Studio preset is too large to import.")
            case .unsupportedLayout: String(localized: "Import one D100H preset with a single layout. Preset packs and extra pages are unsupported.")
            }
        }
    }
}
