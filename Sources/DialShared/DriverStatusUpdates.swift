import Foundation
import Darwin

// The notification contains no device data. Settings always reads the authoritative
// snapshot over the existing message port. Both endpoints run on the main run loop.
private let statusChanged = Notification.Name("\(SharedDriverSettings.appIdentifier).status.v1.\(getuid())")

final class DriverStatusPublisher {
    private var listeningUntil: TimeInterval = 0
    private var nextPermissionCheck: TimeInterval = 0
    private var nextHint: TimeInterval = 0

    /// A status request acknowledges all changes so far. Let the subscription expire
    /// automatically if Settings quits, is hidden, or loses its connection.
    func acknowledge(now: TimeInterval, checkAccess: () -> Void) {
        if now >= nextPermissionCheck {
            nextPermissionCheck = now + 2
            checkAccess()
        }
        listeningUntil = now + 5
        nextHint = 0
    }

    func changed() {
        guard markChanged() else { return }
        DistributedNotificationCenter.default().postNotificationName(
            statusChanged, object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    func markChanged(now: @autoclosure () -> TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard listeningUntil > 0 else { return false }
        let time = now()
        guard time < listeningUntil else {
            listeningUntil = 0
            return false
        }
        // An unacknowledged notification may have been dropped by macOS.
        // Let a later input signal another read without a background retry timer.
        guard time >= nextHint else { return false }
        nextHint = time + 0.1
        return true
    }
}

/// Only the display needs a wakeup when a highlight expires. Keep a bounded set
/// of deadlines instead of creating and cancelling a task for every wheel detent.
struct ActivityPulses<Key: Hashable> {
    private var deadlines: [Key: TimeInterval] = [:]

    mutating func flash(_ key: Key, for seconds: TimeInterval = 0.24,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        deadlines[key] = now + seconds
    }

    mutating func cancel(_ key: Key) { deadlines[key] = nil }

    mutating func expire(at now: TimeInterval) -> [Key] {
        let expired = deadlines.compactMap { $0.value <= now ? $0.key : nil }
        for key in expired { deadlines[key] = nil }
        return expired
    }

    func nextCheck(at now: TimeInterval) -> TimeInterval {
        guard let first = deadlines.values.min() else { return 2 }
        return max(0, min(2, first - now))
    }
}

final class SettingsStatusMonitor {
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var refresh: (() -> Void)?
    private var pendingChanges: () -> Bool = { false }
    private var visible = false
    private var lastRequest: TimeInterval = 0
    var isRunning: Bool { refresh != nil }

    func start(visible: Bool, pendingChanges: @escaping () -> Bool = { false }, refresh: @escaping () -> Void) {
        guard !isRunning else { return }
        self.refresh = refresh
        self.visible = visible
        self.pendingChanges = pendingChanges
        observer = DistributedNotificationCenter.default().addObserver(
            forName: statusChanged, object: nil, queue: .main
        ) { [weak self] _ in self?.schedule(after: 0) }
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        timer?.invalidate()
        timer = nil
        refresh = nil
        pendingChanges = { false }
    }

    deinit { stop() }

    func setVisible(_ value: Bool) {
        guard visible != value else { return }
        visible = value
        timer?.invalidate()
        timer = nil
        if visible { refresh?() }
        else { retryPendingChanges() }
    }

    func requesting() {
        lastRequest = ProcessInfo.processInfo.systemUptime
        timer?.invalidate()
        timer = nil
    }

    func received(_ response: DriverResponse?) {
        // A missing driver may be restarting. Old drivers need the previous frame rate.
        schedule(after: response?.snapshot == nil ? 1 : response?.nextStatusCheck ?? 0)
    }

    // Settings can receive an edit from an agent even with its window minimised.
    func retryPendingChanges() {
        if pendingChanges() { schedule(after: 2) }
    }

    private func schedule(after delay: TimeInterval) {
        guard isRunning, visible || pendingChanges() else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - lastRequest
        let interval = visible ? max(0, 1.0 / 30 - elapsed, delay) : 2
        if let timer, timer.fireDate.timeIntervalSinceNow <= interval { return }
        timer?.invalidate()
        let next = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.timer = nil
            if self.visible || self.pendingChanges() { self.refresh?() }
        }
        next.tolerance = min(0.15, interval * 0.08)
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }
}
