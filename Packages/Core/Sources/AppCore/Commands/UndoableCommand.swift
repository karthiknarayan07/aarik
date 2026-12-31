import Foundation

/// A discrete user action that can be performed and reversed through an `UndoManager`.
@MainActor
public protocol UndoableCommand: AnyObject {
    /// Localized action name shown in the Edit menu.
    var undoActionName: String { get }
    func perform()
    func undo()
}

/// Runs `UndoableCommand` instances on the main actor and registers undo and redo entries with an `UndoManager`.
@MainActor
public final class UndoableCommandRunner {
    private struct CommandBox: @unchecked Sendable {
        let command: any UndoableCommand
    }

    private let undoManagerProvider: @MainActor () -> UndoManager?
    private weak var lastRegisteredUndoManager: UndoManager?

    public init(undoManagerProvider: @escaping @MainActor () -> UndoManager?) {
        self.undoManagerProvider = undoManagerProvider
    }

    public convenience init(undoManager: UndoManager?) {
        self.init { [weak undoManager] in undoManager }
    }

    /// Executes `command` and registers its undo step on the current `UndoManager`, if available.
    public func run(_ command: any UndoableCommand) {
        command.perform()
        registerUndo(for: command)
    }

    /// Removes all undo and redo entries registered by this runner so switching pages or tools leaves no stale targets.
    public func clearUndoableCommands() {
        let current = undoManagerProvider()
        current?.removeAllActions(withTarget: self)
        if let previous = lastRegisteredUndoManager, previous !== current {
            previous.removeAllActions(withTarget: self)
        }
        lastRegisteredUndoManager = nil
    }

    private func registerUndo(for command: any UndoableCommand) {
        guard let undoManager = undoManagerProvider() else { return }
        lastRegisteredUndoManager = undoManager
        let box = CommandBox(command: command)
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.undo(box.command)
            }
        }
        undoManager.setActionName(command.undoActionName)
    }

    private func undo(_ command: any UndoableCommand) {
        command.undo()
        guard let undoManager = undoManagerProvider() else { return }
        lastRegisteredUndoManager = undoManager
        let box = CommandBox(command: command)
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.run(box.command)
            }
        }
        undoManager.setActionName(command.undoActionName)
    }
}
