import Foundation

/// Undo by snapshots of a whole value (the project). Changes that come close
/// together, such as the steps of a slider drag or typing a name, are merged
/// into one undo step.
///
/// Call `didChange(from:)` after every change. The first change of a burst
/// registers an undo back to the value before it; later changes in the burst
/// are covered by the same step. Undo restores that snapshot and registers a
/// redo to the value as it was at that moment.
public final class SnapshotUndo<Value: Equatable> {
    public let undoManager: UndoManager
    /// Changes less than this many seconds apart are merged.
    public var mergeInterval: TimeInterval = 0.75

    private let read: () -> Value
    private let write: (Value) -> Void
    private var lastChange: Date?
    public private(set) var isRestoring = false

    public init(undoManager: UndoManager, read: @escaping () -> Value, write: @escaping (Value) -> Void) {
        self.undoManager = undoManager
        self.read = read
        self.write = write
    }

    public func didChange(from old: Value, actionName: String? = nil, now: Date = Date()) {
        guard !isRestoring, old != read() else { return }
        defer { lastChange = now }
        if let last = lastChange, now.timeIntervalSince(last) < mergeInterval { return }
        register(restoring: old, actionName: actionName)
    }

    /// Starts a new undo step with the next change, however soon it comes.
    public func breakMerge() { lastChange = nil }

    private func register(restoring snapshot: Value, actionName: String?) {
        let um = undoManager
        let group = !um.groupsByEvent && !um.isUndoing && !um.isRedoing
        if group { um.beginUndoGrouping() }
        um.registerUndo(withTarget: self) { target in
            let current = target.read()
            target.isRestoring = true
            target.write(snapshot)
            target.isRestoring = false
            target.lastChange = nil
            target.register(restoring: current, actionName: actionName)
        }
        if let actionName { um.setActionName(actionName) }
        if group { um.endUndoGrouping() }
    }
}
