import Darwin
import Foundation

enum PresetEditConnectionError: LocalizedError {
    case unavailable
    case unsupportedPeer
    case invalidEndpoint
    case invalidFrame
    case system(String, Int32)

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "Dial OSS Settings is not available.")
        case .unsupportedPeer: String(localized: "The preset connection belongs to a different macOS user.")
        case .invalidEndpoint: String(localized: "The private Dial OSS preset connection could not be created.")
        case .invalidFrame: String(localized: "The preset connection received an incomplete or oversized message.")
        case .system(let operation, let code):
            String(localized: "The Dial OSS preset connection failed during \(operation) (error \(code)).")
        }
    }
}

enum PresetEditClient {
    static func send(_ request: PresetEditRequest) async throws -> PresetEditResponse {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try exchange(request) })
            }
        }
    }

    private static func exchange(_ request: PresetEditRequest) throws -> PresetEditResponse {
        let descriptor = try PresetEditSocket.open()
        defer { Darwin.close(descriptor) }
        let result = try PresetEditSocket.address { Darwin.connect(descriptor, $0, $1) }
        if result != 0 {
            let code = errno
            if code == ENOENT || code == ECONNREFUSED { throw PresetEditConnectionError.unavailable }
            throw PresetEditConnectionError.system("connect", code)
        }
        try PresetEditSocket.checkUser(descriptor)
        try PresetEditSocket.write(request, to: descriptor)
        return try PresetEditSocket.read(PresetEditResponse.self, from: descriptor)
    }
}

final class PresetEditListener {
    typealias Handler = @Sendable (PresetEditRequest, @escaping @Sendable (PresetEditResponse) -> Void) -> Void

    private let source: DispatchSourceRead
    private let readers = DispatchQueue(label: "Dial OSS preset connections", qos: .userInitiated, attributes: .concurrent)
    private let handler: Handler

    init(handler: @escaping Handler) throws {
        self.handler = handler
        let directory = PresetEditSocket.directory
        if mkdir(directory, 0o700) != 0 && errno != EEXIST {
            throw PresetEditConnectionError.system("mkdir", errno)
        }
        var information = stat()
        guard lstat(directory, &information) == 0, information.st_uid == getuid(),
              information.st_mode & S_IFMT == S_IFDIR, information.st_mode & 0o077 == 0 else {
            throw PresetEditConnectionError.invalidEndpoint
        }
        let lock = open(directory + "/listener.lock", O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_RDWR, 0o600)
        guard lock >= 0 else { throw PresetEditConnectionError.system("open", errno) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            Darwin.close(lock)
            throw PresetEditConnectionError.system("lock", code)
        }
        do {
            let listener = try PresetEditSocket.open()
            let path = PresetEditSocket.path
            do {
                // Holding the lock makes it safe to remove a socket left by a terminated app.
                if unlink(path) != 0 && errno != ENOENT { throw PresetEditConnectionError.system("unlink", errno) }
                guard try PresetEditSocket.address({ Darwin.bind(listener, $0, $1) }) == 0 else {
                    throw PresetEditConnectionError.system("bind", errno)
                }
                guard chmod(path, 0o600) == 0, listen(listener, 16) == 0,
                      fcntl(listener, F_SETFL, O_NONBLOCK) == 0 else {
                    throw PresetEditConnectionError.system("listen", errno)
                }
            } catch {
                Darwin.close(listener)
                unlink(path)
                throw error
            }
            let queue = DispatchQueue(label: "Dial OSS preset listener", qos: .userInitiated)
            source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
            source.setCancelHandler {
                Darwin.close(listener)
                unlink(path)
                Darwin.close(lock)
            }
            source.setEventHandler { [weak self] in self?.acceptConnection(listener) }
            source.resume()
        } catch {
            Darwin.close(lock)
            throw error
        }
    }

    deinit { source.cancel() }

    private func acceptConnection(_ listener: Int32) {
        let descriptor = accept(listener, nil, nil)
        guard descriptor >= 0 else { return }
        let respond = handler
        let readers = readers
        readers.async {
            do {
                try PresetEditSocket.configure(descriptor)
                try PresetEditSocket.checkUser(descriptor)
                let request = try PresetEditSocket.read(PresetEditRequest.self, from: descriptor)
                respond(request) { response in
                    readers.async {
                        defer { Darwin.close(descriptor) }
                        try? PresetEditSocket.write(response, to: descriptor)
                    }
                }
            } catch {
                try? PresetEditSocket.write(PresetEditResponse(error: error.localizedDescription), to: descriptor)
                Darwin.close(descriptor)
            }
        }
    }
}

private enum PresetEditSocket {
    private static let maximumFrameBytes = 2 * 1024 * 1024

    static var directory: String { "/tmp/dial-oss-edits-\(getuid())" }
    static var path: String { directory + "/settings.sock" }

    static func open() throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw PresetEditConnectionError.system("socket", errno) }
        do {
            try configure(descriptor)
            return descriptor
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }

    static func configure(_ descriptor: Int32) throws {
        var noSignal: Int32 = 1
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(descriptor, F_SETFL, 0) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            throw PresetEditConnectionError.system("configure", errno)
        }
    }

    static func address(_ use: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        try withUnsafeMutableBytes(of: &address.sun_path) { destination in
            guard bytes.count < destination.count else { throw PresetEditConnectionError.invalidEndpoint }
            destination.copyBytes(from: bytes)
        }
        let length = socklen_t(address.sun_len)
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, length) }
        }
    }

    static func checkUser(_ descriptor: Int32) throws {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid() else {
            throw PresetEditConnectionError.unsupportedPeer
        }
    }

    static func read<Value: Decodable>(_ type: Value.Type, from descriptor: Int32) throws -> Value {
        var frame = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while frame.count <= maximumFrameBytes {
            let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw PresetEditConnectionError.invalidFrame }
            let bytes = chunk.prefix(count)
            if let end = bytes.firstIndex(of: 10) {
                frame.append(contentsOf: bytes[..<end])
                guard frame.count <= maximumFrameBytes else { throw PresetEditConnectionError.invalidFrame }
                return try JSONDecoder().decode(type, from: frame)
            }
            frame.append(contentsOf: bytes)
        }
        throw PresetEditConnectionError.invalidFrame
    }

    static func write<Value: Encodable>(_ value: Value, to descriptor: Int32) throws {
        var frame = try JSONEncoder().encode(value)
        guard frame.count <= maximumFrameBytes else { throw PresetEditConnectionError.invalidFrame }
        frame.append(10)
        try frame.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { throw PresetEditConnectionError.invalidFrame }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw PresetEditConnectionError.system("write", errno) }
                offset += count
            }
        }
    }
}
