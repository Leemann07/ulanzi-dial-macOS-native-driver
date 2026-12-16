import Foundation

/// One deadline at a time while no Bluetooth link is active. The interval is
/// measured between scan starts, including time spent probing a candidate.
struct D100HDiscovery {
    typealias Instant = ContinuousClock.Instant

    enum Step: Equatable {
        case scan(until: Instant)
        case wait(until: Instant)
    }

    private static let intervals: [Duration] = [.seconds(8), .seconds(16), .seconds(30), .seconds(60)]
    private var intervalIndex = 0
    private var nextScan: Instant?
    private var retryAfter: [UUID: Instant] = [:]

    mutating func restart() {
        intervalIndex = 0
        nextScan = nil
        retryAfter.removeAll()
    }

    mutating func advance(at now: Instant) -> Step {
        if let nextScan, now < nextScan { return .wait(until: nextScan) }
        retryAfter = retryAfter.filter { $0.value > now }
        nextScan = now + Self.intervals[intervalIndex]
        intervalIndex = min(intervalIndex + 1, Self.intervals.count - 1)
        return .scan(until: now + .seconds(3))
    }

    mutating func failed(_ identifier: UUID, at now: Instant, interruptedScan: Bool) {
        // A failed peripheral can keep topping the system's paired list.
        // Reserve a window for other dials if its handshake displaced discovery.
        let start = interruptedScan ? max(now, nextScan ?? now) : now
        retryAfter[identifier] = start + .seconds(3)
    }

    func canConnect(_ identifier: UUID, pending: UUID?, at now: Instant) -> Bool {
        guard identifier != pending else { return false }
        return retryAfter[identifier].map { now >= $0 } ?? true
    }

    static func isDialName(_ name: String?) -> Bool {
        guard let name else { return false }
        let normalized = name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return ["ulanzidial", "ulanzid100h", "ulanzid100hdial", "d100h", "diallite", "kehwindiallite"].contains(normalized)
    }
}
