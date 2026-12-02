import Foundation

@MainActor
final class SmoothScroller {
    private struct Run {
        let direction: ScrollDirection
        let modifiers: KeyboardModifiers
        let canContinue: () -> Bool
        let post: (ScrollDirection, Int, KeyboardModifiers) -> Void
        var motion: DetentScrollMotion
    }

    private var run: Run?
    private var timer: Timer?

    func trigger(direction: ScrollDirection, pixels: Int, modifiers: KeyboardModifiers,
                 canContinue: @escaping () -> Bool,
                 post: @escaping (ScrollDirection, Int, KeyboardModifiers) -> Void) {
        guard canContinue() else {
            cancel()
            return
        }
        let modifiers = modifiers.actionValue ?? []
        if let run, run.direction == direction, run.modifiers == modifiers, run.canContinue() {
            self.run?.motion.add(pixels: pixels)
            return
        }

        cancel()
        var motion = DetentScrollMotion(now: ProcessInfo.processInfo.systemUptime)
        motion.add(pixels: pixels)
        run = Run(direction: direction, modifiers: modifiers, canContinue: canContinue, post: post, motion: motion)

        let timer = Timer(timeInterval: DetentScrollMotion.tickInterval, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated { self.advance(timer: timer) }
        }
        timer.tolerance = DetentScrollMotion.tickInterval * 0.08
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        run = nil
    }

    private func advance(timer: Timer) {
        guard timer === self.timer else { return }
        guard var run, run.canContinue() else {
            cancel()
            return
        }
        let pixels = run.motion.advance(to: ProcessInfo.processInfo.systemUptime)
        if run.motion.isIdle {
            cancel()
        } else {
            self.run = run
        }
        if pixels > 0 { run.post(run.direction, pixels, run.modifiers) }
    }
}
