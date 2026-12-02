import Foundation

@MainActor
final class PresetEditBroker {
    private struct Turn {
        let id = UUID()
        let started = ContinuousClock.now
        var response = PresetEditResponse(stage: .readingPresets, finished: false)
        var task: Task<Void, Never>?
    }

    private let model: DialModel
    private var listener: PresetEditListener?
    private var turns: [UUID: Turn] = [:]

    init(model: DialModel) throws {
        self.model = model
        listener = try PresetEditListener { [weak self] request, reply in
            Task { @MainActor in
                reply(self?.handle(request) ?? PresetEditResponse(error: PresetEditConnectionError.unavailable.localizedDescription))
            }
        }
    }

    func stop() {
        for sessionID in Array(turns.keys) { cancel(sessionID) }
        listener = nil
    }

    private func handle(_ request: PresetEditRequest) -> PresetEditResponse {
        do {
            switch request {
            case .prepare(let proposal):
                return .init(review: try model.preparePresetEdit(proposal))
            case .apply(let id):
                return .init(receipt: try model.applyPresetEdit(id))
            case .discard(let id):
                model.discardPresetEdit(id)
                return .init()
            case .plan(let sessionID, let messages):
                return try beginTurn(sessionID, messages: messages)
            case .poll(let sessionID):
                return turns[sessionID]?.response ?? .init(error: String(localized: "This preset editing session has ended."))
            case .cancel(let sessionID):
                cancel(sessionID)
                return .init()
            }
        } catch PresetEditTransactionError.changedMappings {
            return .init(error: PresetEditTransactionError.changedMappings.localizedDescription, stale: true)
        } catch {
            return .init(error: error.localizedDescription)
        }
    }

    private func beginTurn(_ sessionID: UUID, messages: [PresetEditMessage]) throws -> PresetEditResponse {
        let now = ContinuousClock.now
        let expired = turns.filter { $0.value.response.finished && $0.value.started.duration(to: now) > .seconds(600) }
        for id in expired.keys { cancel(id) }
        guard messages.count <= 40, turns.count < 24 || turns[sessionID] != nil,
              messages.last?.role == .user, messages.last?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw PresetEditTransactionError.malformedOperation
        }
        cancel(sessionID)
        let turn = Turn()
        turns[sessionID] = turn
        let snapshot = model.mappings
        turns[sessionID]?.task = Task { [weak self] in
            guard let self else { return }
            let outcome: PresetEditResponse
            do {
                self.advance(.planning, sessionID: sessionID, turnID: turn.id)
                let plan = try await DialIntelligencePlanner.plan(messages: messages, settings: snapshot, progress: { [weak self] stage in
                    self?.advance(stage, sessionID: sessionID, turnID: turn.id)
                })
                try Task.checkCancellation()
                if let changes = plan.proposedChanges {
                    guard snapshot == self.model.mappings else { throw PresetEditTransactionError.changedMappings }
                    self.advance(.reviewing, sessionID: sessionID, turnID: turn.id)
                    outcome = .init(review: try self.model.preparePresetEdit(changes.proposal, verifiedShortcuts: true,
                                                                           physicalTransfers: changes.transfers))
                } else if case .reply(let text, let shortcuts) = plan {
                    outcome = .init(message: Self.reply(text, shortcuts: shortcuts), shortcuts: shortcuts.isEmpty ? nil : shortcuts)
                } else {
                    throw PresetEditTransactionError.malformedOperation
                }
            } catch {
                if Task.isCancelled { return }
                outcome = .init(error: error.localizedDescription)
            }
            guard self.turns[sessionID]?.id == turn.id else {
                if let review = outcome.review { self.model.discardPresetEdit(review.id) }
                return
            }
            self.turns[sessionID]?.response = outcome
            self.turns[sessionID]?.task = nil
        }
        return turn.response
    }

    private func advance(_ stage: PresetEditStage, sessionID: UUID, turnID: UUID) {
        guard turns[sessionID]?.id == turnID else { return }
        turns[sessionID]?.response.stage = stage
    }

    private func cancel(_ sessionID: UUID) {
        guard let turn = turns.removeValue(forKey: sessionID) else { return }
        turn.task?.cancel()
        if let review = turn.response.review { model.discardPresetEdit(review.id) }
    }

    private static func reply(_ text: String?, shortcuts: [AppShortcutMatch]) -> String {
        let sources = shortcuts.enumerated().map { index, match in
            let location = match.menuPath?.joined(separator: " › ") ?? match.source.title
            return "\(index + 1). \(match.command) · \(match.shortcut.label) · \(location)"
        }
        return ([text].compactMap { $0 }.filter { !$0.isEmpty } + sources).joined(separator: "\n")
    }
}
