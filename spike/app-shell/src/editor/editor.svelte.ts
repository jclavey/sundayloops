// The editor's state: the project, the selection and undo. The project is
// immutable; every edit goes through `change`, which records undo (merging
// quick successive changes such as a slider drag into one step) and hands the
// new scene straight to the renderer, without waiting for Svelte to update.

import { clamp, link, withSetting } from "../core/content";
import { findType, param, type Value } from "../core/declarations";
import { decodeProject, encodeProject } from "../core/file";
import {
  addLayer, duplicateLayer, moveLayer, newLayer, removeLayer, updateLayer, type Layer, type Project,
} from "../core/project";
import { buildScene, type Scene } from "../core/scene";
import { loopPlan, type LoopPlan } from "../core/solver";
import { SnapshotUndo } from "../core/undo";

export type SceneSink = (scene: Scene, changedAt: number) => void;

export class Editor {
  project = $state.raw<Project>(undefined as unknown as Project);
  plan = $state.raw<LoopPlan>(undefined as unknown as LoopPlan);
  /** The selected layer's id, or "project" for the project's own settings. */
  selected = $state<string>("project");
  /** Where the project's images are, as a URL prefix. */
  assetBase = $state("projects/assets");
  fileName = $state("");
  private history = new SnapshotUndo<Project>();
  /** Bumped on every change, so undo's state re-reads. */
  private version = $state(0);
  sink: SceneSink = () => {};

  constructor(p: Project) { this.load(p, ""); }

  load(p: Project, fileName: string) {
    this.project = p;
    this.plan = loopPlan(p);
    this.fileName = fileName;
    this.selected = p.layers.at(-1)?.id ?? "project";
    this.history.clear();
    this.version++;
    this.sink(buildScene(p, this.plan), performance.now());
  }

  async open(url: string) {
    const text = await (await fetch(url)).text();
    this.load(decodeProject(text), url.split("/").pop() ?? url);
  }

  saveText(): string { return encodeProject(this.project); }

  get canUndo() { void this.version; return this.history.canUndo; }
  get canRedo() { void this.version; return this.history.canRedo; }
  get undoName() { void this.version; return this.history.undoName; }
  get redoName() { void this.version; return this.history.redoName; }

  /** Applies an edit. `name` labels the undo step ("Undo Density"). */
  change(edit: (p: Project) => Project, name?: string) {
    const t = performance.now();
    const old = this.project;
    const next = edit(old);
    if (next === old) return;
    this.set(next, t);
    this.history.didChange(old, next, name, t);
    this.version++;
  }

  private set(p: Project, t: number) {
    this.project = p;
    this.plan = loopPlan(p);
    this.sink(buildScene(p, this.plan), t);
  }

  /** Ends the current merged step (a slider released, a field left). */
  endEdit() { this.history.breakMerge(); }

  undo() { const p = this.history.undo(this.project); if (p) { this.set(p, performance.now()); this.fixSelection(); this.version++; } }
  redo() { const p = this.history.redo(this.project); if (p) { this.set(p, performance.now()); this.fixSelection(); this.version++; } }

  private fixSelection() {
    if (this.selected !== "project" && !this.project.layers.some((l) => l.id === this.selected)) {
      this.selected = this.project.layers.at(-1)?.id ?? "project";
    }
  }

  get layer(): Layer | undefined { return this.project.layers.find((l) => l.id === this.selected); }

  // MARK: - Edits

  setSetting(layerId: string, id: string, v: Value, label?: string) {
    this.change((p) => updateLayer(p, layerId, (l) => {
      const spec = param(l.content.type, id);
      return spec ? { ...l, content: withSetting(l.content, id, clamp(spec, v)) } : l;
    }), label);
  }

  linkColors(layerId: string, id: string, on: boolean) {
    this.change((p) => updateLayer(p, layerId, (l) => ({ ...l, content: link(l.content, id, on, [...p.palette]) })),
      on ? "Follow Palette" : "Own Colours");
    this.endEdit();
  }

  setLayer(layerId: string, fields: Partial<Omit<Layer, "id" | "content">>, label: string) {
    this.change((p) => updateLayer(p, layerId, (l) => ({ ...l, ...fields })), label);
  }

  add(typeId: string) {
    const type = findType(typeId);
    if (!type) return;
    const layer = newLayer(type, { followingPalette: true, seed: 1 + Math.floor(Math.random() * 0xfffff) });
    const above = this.selected !== "project" ? this.selected : undefined;
    this.change((p) => addLayer(p, layer, above), `Add ${type.name}`);
    this.selected = layer.id;
    this.endEdit();
  }

  remove(id = this.selected) {
    let next: string | undefined;
    this.change((p) => { const [q, n] = removeLayer(p, id); next = n; return q; }, "Remove Layer");
    if (next) this.selected = next;
    this.endEdit();
  }

  duplicate(id = this.selected) {
    let copy: string | undefined;
    this.change((p) => { const [q, c] = duplicateLayer(p, id); copy = c; return q; }, "Duplicate Layer");
    if (copy) this.selected = copy;
    this.endEdit();
  }

  move(id: string, delta: number) {
    this.change((p) => moveLayer(p, id, delta), "Move Layer");
    this.endEdit();
  }

  setProject(fields: Partial<Project>, label: string) {
    this.change((p) => ({ ...p, ...fields }), label);
  }
}
