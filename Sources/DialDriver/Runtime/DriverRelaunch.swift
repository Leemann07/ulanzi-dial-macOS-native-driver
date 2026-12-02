import Darwin
import Darwin.crt_externs
import Foundation

enum DriverRelaunch {
    private static let helperArgument = "--wait-to-reopen-driver"

    static func schedule() throws {
        guard let executable = Bundle.main.executableURL else { throw POSIXError(.ENOENT) }

        // A login item's job may clean up its process group as the driver exits.
        var attributes: posix_spawnattr_t?
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID)))

        let argumentStrings = [executable.path, helperArgument, String(getpid())]
        var arguments: [UnsafeMutablePointer<CChar>?] = argumentStrings.map { argument in
            argument.withCString { strdup($0) }
        }
        defer { arguments.forEach { free($0) } }
        guard arguments.allSatisfy({ $0 != nil }) else { throw POSIXError(.ENOMEM) }
        arguments.append(nil)

        var helperPID: pid_t = 0
        try check(posix_spawn(&helperPID, executable.path, nil, &attributes, &arguments, _NSGetEnviron().pointee))
    }

    static func runHelperIfRequested() {
        let arguments = CommandLine.arguments
        guard arguments.dropFirst().first == helperArgument else { return }
        guard arguments.count == 3, let parent = pid_t(arguments[2]), parent > 1 else { exit(EXIT_FAILURE) }

        // Wait for the old driver to release its IPC port and hardware connection.
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        while getppid() == parent {
            guard ProcessInfo.processInfo.systemUptime < deadline else { exit(EXIT_FAILURE) }
            usleep(50_000)
        }

        let launch = Process()
        launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launch.arguments = ["-g", Bundle.main.bundleURL.path]
        do {
            try launch.run()
        } catch {
            exit(EXIT_FAILURE)
        }
        launch.waitUntilExit()
        exit(launch.terminationStatus)
    }

    private static func check(_ status: Int32) throws {
        if status != 0 { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO) }
    }
}
