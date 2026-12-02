import Foundation

@MainActor
final class MacroRunner {
    private var nextGroup: [String: Int] = [:]
    private var task: Task<Void, Never>?
    private var currentRun: UUID?

    func run(_ macro: DialMacro, canContinue: @escaping () -> Bool, perform: @escaping (DialAction) -> Void) {
        guard !macro.groups.isEmpty, canContinue() else { return }
        let index = (nextGroup[macro.id] ?? 0) % macro.groups.count
        let steps = macro.groups[index]
        guard steps.allSatisfy(\.isSupported) else { return }

        cancel()
        nextGroup[macro.id] = (index + 1) % macro.groups.count
        guard !steps.isEmpty else { return }

        let run = UUID()
        currentRun = run
        task = Task { @MainActor [weak self] in
            defer {
                if self?.currentRun == run {
                    self?.task = nil
                    self?.currentRun = nil
                }
            }

            for step in steps {
                for repetition in 0..<step.repetitions {
                    let delay = repetition == 0 ? step.delay : step.repeatInterval
                    if delay > 0 {
                        do {
                            try await Task.sleep(for: .milliseconds(delay))
                        } catch {
                            return
                        }
                    } else {
                        // Allow foreground-app and disconnect notifications between immediate steps.
                        await Task.yield()
                    }

                    guard !Task.isCancelled, canContinue() else { return }
                    if step.action.kind != .none { perform(step.action) }
                }
            }
        }
    }

    func cancel(resetGroups: Bool = false) {
        task?.cancel()
        task = nil
        currentRun = nil
        if resetGroups { nextGroup.removeAll() }
    }
}
