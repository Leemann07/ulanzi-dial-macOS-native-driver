import Foundation

@MainActor
final class ButtonHold {
    private struct Press {
        let task: Task<Void, Never>
        let release: (() -> Void)?
    }

    private var presses: [D100HControl: Press] = [:]

    func begin(_ control: D100HControl, mode: ButtonRepeatMode, canContinue: @escaping () -> Bool,
               perform: @escaping () -> Void, release: (() -> Void)? = nil) {
        guard presses[control] == nil, canContinue() else { return }
        guard control.supportsHold, mode != .once else {
            perform()
            return
        }

        let interval: Duration
        switch mode {
        case .once: return
        case .hold: interval = .milliseconds(125)
        case .interval(let milliseconds):
            let range = ButtonRepeatMode.intervalRange
            interval = .milliseconds(min(max(milliseconds, range.lowerBound), range.upperBound))
        }

        let clock = ContinuousClock()
        // Fail safe if notifications stop before an observable disconnect or button-up.
        let deadline = clock.now.advanced(by: .seconds(30))
        let task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let next = min(clock.now.advanced(by: interval), deadline)
                try? await clock.sleep(until: next)
                guard !Task.isCancelled, let self else { return }
                if clock.now >= deadline || !canContinue() {
                    self.end(control)
                    return
                }
                if case .interval = mode { perform() }
            }
        }
        presses[control] = Press(task: task, release: mode == .hold ? release : nil)
        perform()
    }

    func end(_ control: D100HControl) {
        guard let press = presses.removeValue(forKey: control) else { return }
        press.task.cancel()
        press.release?()
    }

    func cancel() {
        for control in Array(presses.keys) { end(control) }
    }
}
