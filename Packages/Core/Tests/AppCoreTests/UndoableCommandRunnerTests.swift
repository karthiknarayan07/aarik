import AppCore
import Foundation
import Testing

@MainActor
@Suite("UndoableCommandRunner")
struct UndoableCommandRunnerTests {
    @MainActor
    private final class RecordedCommand: UndoableCommand {
        let undoActionName: String
        private let onPerform: @MainActor () -> Void
        private let onUndo: @MainActor () -> Void

        init(
            name: String,
            onPerform: @escaping @MainActor () -> Void,
            onUndo: @escaping @MainActor () -> Void
        ) {
            self.undoActionName = name
            self.onPerform = onPerform
            self.onUndo = onUndo
        }

        func perform() {
            onPerform()
        }

        func undo() {
            onUndo()
        }
    }

    @MainActor
    private final class ExternalTarget {
        var undoCount = 0
    }

    @Test func runPerformsCommandAndSupportsUndoRedoCycles() {
        let undoManager = UndoManager()
        let runner = UndoableCommandRunner(undoManager: undoManager)
        var value = 0

        let command = RecordedCommand(
            name: "Increment Value",
            onPerform: { value += 1 },
            onUndo: { value -= 1 }
        )

        runner.run(command)
        #expect(value == 1)
        #expect(undoManager.canUndo)
        #expect(!undoManager.canRedo)
        #expect(undoManager.undoActionName == "Increment Value")

        undoManager.undo()
        #expect(value == 0)
        #expect(!undoManager.canUndo)
        #expect(undoManager.canRedo)
        #expect(undoManager.redoActionName == "Increment Value")

        undoManager.redo()
        #expect(value == 1)
        #expect(undoManager.canUndo)
        #expect(!undoManager.canRedo)
        #expect(undoManager.undoActionName == "Increment Value")

        undoManager.undo()
        #expect(value == 0)
        #expect(undoManager.canRedo)
    }

    @Test func multipleCommandsUndoInReverseAndRedoInForwardOrder() {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let runner = UndoableCommandRunner(undoManager: undoManager)
        var events: [String] = []

        let first = RecordedCommand(
            name: "First Action",
            onPerform: { events.append("do-1") },
            onUndo: { events.append("undo-1") }
        )
        let second = RecordedCommand(
            name: "Second Action",
            onPerform: { events.append("do-2") },
            onUndo: { events.append("undo-2") }
        )

        undoManager.beginUndoGrouping()
        runner.run(first)
        undoManager.endUndoGrouping()

        undoManager.beginUndoGrouping()
        runner.run(second)
        undoManager.endUndoGrouping()

        #expect(events == ["do-1", "do-2"])
        #expect(undoManager.undoActionName == "Second Action")

        undoManager.undo()
        #expect(events == ["do-1", "do-2", "undo-2"])
        #expect(undoManager.undoActionName == "First Action")

        undoManager.undo()
        #expect(events == ["do-1", "do-2", "undo-2", "undo-1"])
        #expect(!undoManager.canUndo)

        undoManager.redo()
        undoManager.redo()
        #expect(events == ["do-1", "do-2", "undo-2", "undo-1", "do-1", "do-2"])
    }

    @Test func clearUndoableCommandsRemovesOnlyRunnersUndoAndRedoEntries() {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let runner = UndoableCommandRunner(undoManager: undoManager)
        let external = ExternalTarget()
        var commandValue = 0

        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: external) { target in
            MainActor.assumeIsolated {
                target.undoCount += 1
            }
        }
        undoManager.setActionName("External Action")
        undoManager.endUndoGrouping()

        let command = RecordedCommand(
            name: "Runner Action",
            onPerform: { commandValue += 1 },
            onUndo: { commandValue -= 1 }
        )
        undoManager.beginUndoGrouping()
        runner.run(command)
        undoManager.endUndoGrouping()

        undoManager.undo()
        #expect(commandValue == 0)
        #expect(undoManager.canRedo)

        runner.clearUndoableCommands()
        #expect(!undoManager.canRedo)
        #expect(undoManager.canUndo)
        #expect(undoManager.undoActionName == "External Action")

        undoManager.undo()
        #expect(external.undoCount == 1)
        #expect(commandValue == 0)
    }

    @Test func clearUndoableCommandsCleansPreviousUndoManagerAfterProviderSwitch() {
        let managerA = UndoManager()
        let managerB = UndoManager()
        var activeManager: UndoManager? = managerA
        let runner = UndoableCommandRunner { activeManager }

        let command = RecordedCommand(name: "Switch Action", onPerform: {}, onUndo: {})
        runner.run(command)
        #expect(managerA.canUndo)

        activeManager = managerB
        runner.clearUndoableCommands()

        #expect(!managerA.canUndo)
        #expect(!managerB.canUndo)
    }

    @Test func runPerformsCommandEvenWithoutUndoManager() {
        let runner = UndoableCommandRunner(undoManager: nil)
        var performed = false

        let command = RecordedCommand(
            name: "No Undo Manager",
            onPerform: { performed = true },
            onUndo: { performed = false }
        )

        runner.run(command)
        #expect(performed)
        runner.clearUndoableCommands()
    }

    @Test func convenienceInitHoldsUndoManagerWeakly() {
        weak var weakUndoManager: UndoManager?
        let runner: UndoableCommandRunner = autoreleasepool {
            let undoManager = UndoManager()
            weakUndoManager = undoManager
            return UndoableCommandRunner(undoManager: undoManager)
        }

        #expect(weakUndoManager == nil)
        var performed = false
        runner.run(RecordedCommand(name: "After Dealloc", onPerform: { performed = true }, onUndo: {}))
        #expect(performed)
    }
}
