import Foundation

@main
@MainActor
struct SettingsHistoryTests {
    static func main() async {
        await runAsyncTests("Dial settings history", [
            ("Coalesces each text edit and supports undo and redo", testCoalescing),
            ("Returning to the original text leaves no edit", testRevertedEdit),
            ("A new edit after undo clears the redo stack", testEditAfterUndo),
            ("A failed undo can be retried", testFailedUndo),
            ("A failed redo can be retried", testFailedRedo),
            ("Evicts the oldest entries when the history reaches capacity", testHistoryCapacity),
        ])
    }

    private enum TestError: Error { case failedApply }

    private final class Value {
        var text = ""
        var failing = false
    }

    private static func change(_ value: Value, to text: String, history: SettingsHistory, field: String? = "description") {
        let previous = value.text
        value.text = text
        history.record("Edit Text", from: previous, to: text, coalescingKey: field) {
            if value.failing { throw TestError.failedApply }
            value.text = $0
        }
    }

    private static func testCoalescing() throws {
        let history = SettingsHistory()
        let value = Value()
        change(value, to: "M", history: history)
        change(value, to: "Map", history: history)
        history.finishCoalescing()
        change(value, to: "Mapping", history: history)

        try history.undo()
        try expectEqual(value.text, "Map", "Undo the last text edit")
        try expectEqual(history.undoName, "Edit Text", "Earlier edit is still available")
        try expectEqual(history.redoName, "Edit Text", "The last edit now supports redo")
        try history.undo()
        try expect(value.text.isEmpty && history.undoName == nil, "The two keystrokes undo together")
        try history.redo()
        try expectEqual(value.text, "Map", "Redo restores the entire coalesced edit")
        try history.redo()
        try expect(value.text == "Mapping" && history.redoName == nil, "Redo restores the last edit and drains the stack")
    }

    private static func testRevertedEdit() throws {
        let history = SettingsHistory()
        let value = Value()
        change(value, to: "Map", history: history)
        history.finishCoalescing()
        change(value, to: "Mapping", history: history)
        history.finishCoalescing()
        change(value, to: "Draft", history: history)
        change(value, to: "Mapping", history: history)
        try history.undo()
        try expectEqual(value.text, "Map", "Undo moves past an edit reverted during typing")
    }

    private static func testEditAfterUndo() throws {
        let history = SettingsHistory()
        let value = Value()
        change(value, to: "Map", history: history)
        change(value, to: "Mapping", history: history, field: "text")
        try history.undo()
        try expectEqual(value.text, "Map", "A different field starts a separate edit")

        var showsList = true
        history.record("Change Mapping View", from: false, to: true) { showsList = $0 }
        try expect(history.redoName == nil, "Editing after undo clears redo")
        try history.undo()
        try expect(!showsList && value.text == "Map", "Settings edits can undo independently")
        try history.redo()
        try expect(showsList, "Redo restores the settings edit")
    }

    private static func testFailedUndo() throws {
        let history = SettingsHistory()
        let value = Value()
        change(value, to: "Map", history: history)
        history.finishCoalescing()
        change(value, to: "Complete", history: history)
        value.failing = true
        do {
            try history.undo()
            try fail("Undo must report a failed application")
        } catch TestError.failedApply {
            try expect(value.text == "Complete" && history.undoName == "Edit Text" && history.redoName == nil,
                       "A failed undo leaves both stacks and settings unchanged")
        }
        value.failing = false
        try history.undo()
        try expectEqual(value.text, "Map", "Retrying undo works after a transient error")
    }

    private static func testFailedRedo() throws {
        let history = SettingsHistory()
        let value = Value()
        change(value, to: "Map", history: history)
        try history.undo()
        value.failing = true
        do {
            try history.redo()
            try fail("Redo must report a failed application")
        } catch TestError.failedApply {
            try expect(value.text.isEmpty && history.undoName == nil && history.redoName == "Edit Text",
                       "A failed redo leaves both stacks and settings unchanged")
        }
        value.failing = false
        try history.redo()
        try expectEqual(value.text, "Map", "Retrying redo restores the previous edit")
    }

    private static func testHistoryCapacity() throws {
        let history = SettingsHistory(limit: 4)
        let value = Value()
        for number in 1...6 { change(value, to: String(number), history: history, field: nil) }
        for _ in 0..<4 { try history.undo() }
        try expectEqual(value.text, "2", "Undo restores all four retained edits")
        try expect(history.undoName == nil, "Discarded edits are unavailable")
    }
}
