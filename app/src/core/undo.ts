// Undo by snapshots of the whole project (LoopCore/SnapshotUndo.swift).
// Changes that come close together, such as the steps of a slider drag, are
// merged into one undo step. The project is immutable, so a snapshot is just
// a reference.

export interface Step<T> { value: T; name?: string }

export class SnapshotUndo<T> {
  /** Changes less than this many milliseconds apart are merged. */
  mergeInterval = 750;
  private undoStack: Step<T>[] = [];
  private redoStack: Step<T>[] = [];
  private lastChange: number | undefined;

  /** Call after every change, with the value before it. */
  didChange(old: T, current: T, name?: string, now = performance.now()) {
    if (old === current) return;
    const merge = this.lastChange !== undefined && now - this.lastChange < this.mergeInterval;
    this.lastChange = now;
    if (merge) return;
    this.undoStack.push({ value: old, name });
    this.redoStack = [];
  }

  /** Starts a new undo step with the next change, however soon it comes. */
  breakMerge() { this.lastChange = undefined; }

  get canUndo() { return this.undoStack.length > 0; }
  get canRedo() { return this.redoStack.length > 0; }
  get undoName() { return this.undoStack.at(-1)?.name; }
  get redoName() { return this.redoStack.at(-1)?.name; }

  /** Returns the value to restore, given the current one, or undefined. */
  undo(current: T): T | undefined {
    const s = this.undoStack.pop();
    if (!s) return undefined;
    this.redoStack.push({ value: current, name: s.name });
    this.lastChange = undefined;
    return s.value;
  }

  redo(current: T): T | undefined {
    const s = this.redoStack.pop();
    if (!s) return undefined;
    this.undoStack.push({ value: current, name: s.name });
    this.lastChange = undefined;
    return s.value;
  }

  clear() { this.undoStack = []; this.redoStack = []; this.lastChange = undefined; }
}
