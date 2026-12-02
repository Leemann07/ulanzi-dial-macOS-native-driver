import Foundation

/// Each entry applies the complete state of one edit so undo and redo use the same path as the edit.
@MainActor
final class SettingsHistory {
    private struct Change {
        let name: String
        let original: Any
        var coalescingKey: AnyHashable?
        let undo: () throws -> Void
        let redo: () throws -> Void
    }

    private let limit: Int
    private var past: [Change] = []
    private var future: [Change] = []

    init(limit: Int = 100) {
        precondition(limit > 0)
        self.limit = limit
    }

    var undoName: String? { past.last?.name }
    var redoName: String? { future.last?.name }

    func record<Value: Equatable>(_ name: String, from previous: Value, to current: Value,
                                  coalescingKey: AnyHashable? = nil, apply: @escaping (Value) throws -> Void) {
        guard previous != current else { return }
        let original: Value
        if let coalescingKey, let last = past.last, last.coalescingKey == coalescingKey,
           let first = last.original as? Value {
            original = first
            past.removeLast()
        } else {
            original = previous
            finishCoalescing()
        }
        future.removeAll()
        guard original != current else { return }
        past.append(Change(name: name, original: original, coalescingKey: coalescingKey,
                           undo: { try apply(original) }, redo: { try apply(current) }))
        if past.count > limit { past.removeFirst() }
    }

    func finishCoalescing() {
        guard let last = past.indices.last else { return }
        past[last].coalescingKey = nil
    }

    func undo() throws {
        finishCoalescing()
        guard let change = past.last else { return }
        try change.undo()
        past.removeLast()
        future.append(change)
    }

    func redo() throws {
        finishCoalescing()
        guard let change = future.last else { return }
        try change.redo()
        future.removeLast()
        past.append(change)
    }
}
