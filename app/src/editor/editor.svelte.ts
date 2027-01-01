// The editor's state: the project, the selection and undo. The project is
// immutable; every edit goes through `change`, which records undo (merging
// quick successive changes such as a slider drag into one step) and hands the
// new scene straight to the renderer, without waiting for Svelte to update.

import { clamp, converted, link, withSetting } from "../core/content";
import { canBeBackground, findType, param, type Value } from "../core/declarations";
import { decodeProject, encodeProject } from "../core/file";
import {
  addLayer, duplicateLayer, indexOf, moveLayer, newLayer, removeLayer, updateLayer, type Grade, type Layer, type LoopSettings, type Project,
} from "../core/project";
import { buildScene, type Scene } from "../core/scene";
import { loopPlan, type LoopPlan } from "../core/solver";
import { SnapshotUndo } from "../core/undo";
import { httpAssets, type AssetSource } from "../files/assets";

/** `opened`: a new project (its first frame waits for shaders and images), not an edit. */
export type SceneSink = (scene: Scene, changedAt: number, opened?: boolean) => void;

export class Editor {
  project = $state.raw<Project>(undefined as unknown as Project);
  plan = $state.raw<LoopPlan>(undefined as unknown as LoopPlan);
  /** The selected layer's id, or "" for the whole design (the layer list's top row: the project's own settings). */
  selected = $state<string>("");
  /** Where the project's images are. */
  assets = $state.raw<AssetSource>(httpAssets("projects/assets", ["star.png"]));
  /** The images in it, for the picker. */
  assetNames = $state<string[]>([]);
  /** Whether assetNames is this project's yet (not while it's being read, so nothing shows as missing meanwhile). */
  assetsListed = $state(false);
  fileName = $state("");
  /** Changed since it was opened or saved. */
  edited = $state(false);
  /** Imports an image into the project's assets (set by the document, in Tauri). */
  importImage?: () => Promise<string | undefined>;
  /** Called after every change (for autosave). */
  onChanged: () => void = () => {};
  private history = new SnapshotUndo<Project>();
  /** Bumped on every change, so undo's state re-reads. */
  private version = $state(0);
  sink: SceneSink = () => {};

  constructor(p: Project) { this.load(p, ""); }

  load(p: Project, fileName: string, assets?: AssetSource) {
    if (assets) this.assets = assets;
    this.assetsListed = false;
    void this.refreshAssets();
    this.edited = false;
    this.project = p;
    this.plan = loopPlan(p);
    this.fileName = fileName;
    this.selected = p.layers.at(-1)?.id ?? "";
    this.history.clear();
    this.version++;
    this.sink(buildScene(p, this.plan), performance.now(), true);
  }

  /** Sends the scene again (a new renderer, after the GPU was reset). */
  resend() { this.sink(buildScene(this.project, this.plan), performance.now(), true); }

  async refreshAssets() { this.assetNames = await this.assets.list(); this.assetsListed = true; }

  /** Opens one of the example projects over HTTP (as a plain browser can). */
  async open(url: string) {
    const text = await (await fetch(url)).text();
    this.load(decodeProject(text), url.split("/").pop() ?? url, httpAssets("projects/assets", ["star.png"]));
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
    this.edited = true;
    this.onChanged();
  }

  /** A change that isn't an undo step (naming the project when it's saved). */
  quietly(edit: (p: Project) => Project) { this.set(edit(this.project), performance.now()); }

  private set(p: Project, t: number) {
    this.project = p;
    this.plan = loopPlan(p);
    this.sink(buildScene(p, this.plan), t);
  }

  /** Ends the current merged step (a slider released, a field left). */
  endEdit() { this.history.breakMerge(); }

  undo() { const p = this.history.undo(this.project); if (p) { this.set(p, performance.now()); this.fixSelection(); this.version++; this.edited = true; this.onChanged(); } }
  redo() { const p = this.history.redo(this.project); if (p) { this.set(p, performance.now()); this.fixSelection(); this.version++; this.edited = true; this.onChanged(); } }

  private fixSelection() {
    if (this.selected && !this.project.layers.some((l) => l.id === this.selected)) this.selected = this.project.layers.at(-1)?.id ?? "";
  }

  get layer(): Layer | undefined { return this.project.layers.find((l) => l.id === this.selected); }

  // MARK: - Edits

  /** A named change as its own undo step (not merged with the one before or after). */
  perform(name: string, edit: (p: Project) => Project) {
    this.endEdit();
    this.change(edit, name);
    this.endEdit();
  }

  /** Whether a layer can be edited: locked layers can't (except to unlock, hide or show them). */
  private editable(layerId: string) { return this.project.layers.some((l) => l.id === layerId && !l.isLocked); }

  setSetting(layerId: string, id: string, v: Value, label?: string) {
    if (!this.editable(layerId)) return;
    this.change((p) => updateLayer(p, layerId, (l) => {
      const spec = param(l.content.type, id);
      return spec ? { ...l, content: withSetting(l.content, id, clamp(spec, v)) } : l;
    }), label);
  }

  /** Several settings as one undo step (a library sprite and the fit it's drawn for). */
  setSettings(layerId: string, values: Record<string, Value>, label: string) {
    if (!this.editable(layerId)) return;
    this.perform(label, (p) => updateLayer(p, layerId, (l) => {
      let content = l.content;
      for (const [id, v] of Object.entries(values)) {
        const spec = param(content.type, id);
        if (spec) content = withSetting(content, id, clamp(spec, v));
      }
      return { ...l, content };
    }));
  }

  linkColors(layerId: string, id: string, on: boolean) {
    if (!this.editable(layerId)) return;
    this.perform(on ? "Follow Palette" : "Own Colours",
      (p) => updateLayer(p, layerId, (l) => ({ ...l, content: link(l.content, id, on, [...p.palette]) })));
  }

  /** Name, opacity or blend mode (merged while dragging). */
  setLayer(layerId: string, fields: Partial<Pick<Layer, "name" | "opacity" | "blendMode">>, label: string) {
    if (!this.editable(layerId)) return;
    this.change((p) => updateLayer(p, layerId, (l) => ({ ...l, ...fields })), label);
  }

  toggleVisible(id: string) {
    const l = this.project.layers.find((x) => x.id === id);
    if (l) this.perform(l.isVisible ? "Hide Layer" : "Show Layer", (p) => updateLayer(p, id, (x) => ({ ...x, isVisible: !x.isVisible })));
  }

  toggleLocked(id: string) {
    const l = this.project.layers.find((x) => x.id === id);
    if (l) this.perform(l.isLocked ? "Unlock Layer" : "Lock Layer", (p) => updateLayer(p, id, (x) => ({ ...x, isLocked: !x.isLocked })));
  }

  newSeed(id: string) {
    if (!this.editable(id)) return;
    this.perform("Shuffle Pattern", (p) => updateLayer(p, id, (l) => ({ ...l, seed: randomSeed() })));
  }

  /** Changes the background's type, keeping the settings both types share (its colours, say). */
  setBackgroundType(typeId: string) {
    const type = findType(typeId), bg = this.project.layers[0];
    if (!type || !canBeBackground(type) || !bg || bg.content.type.id === typeId || bg.isLocked) return;
    this.perform("Change Background", (p) => updateLayer(p, bg.id, (l) => ({
      ...l, content: converted(l.content, type), name: l.name === l.content.type.name ? type.name : l.name })));
  }

  /** Adds a layer of a type at its defaults, following the palette; `seed` makes it the one the Add gallery showed. */
  add(typeId: string, seed = randomSeed()) {
    const type = findType(typeId);
    if (!type) return;
    this.addLayer(newLayer(type, { followingPalette: true, seed }), `Add ${type.name}`);
  }

  /** Adds a layer at the top of the stack, and selects it. Always the top, so the Add gallery's pictures
   *  (each type drawn over the whole design) show exactly what adding it does. */
  addLayer(layer: Layer, name: string) {
    this.perform(name, (p) => addLayer(p, layer));
    this.selected = layer.id;
  }

  remove(id = this.selected) {
    let next: string | undefined;
    this.perform("Delete Layer", (p) => { const [q, n] = removeLayer(p, id); next = n; return q; });
    if (next) this.selected = next;
  }

  duplicate(id = this.selected) {
    const seed = randomSeed();
    let copy: string | undefined;
    this.perform("Duplicate Layer", (p) => { const [q, c] = duplicateLayer(p, id, seed); copy = c; return q; });
    if (copy) this.selected = copy;
  }

  move(id: string, delta: number) {
    this.perform(delta > 0 ? "Move Layer Up" : "Move Layer Down", (p) => moveLayer(p, id, delta));
  }

  /** Drag and drop in the layer list: puts a layer at a stack index (1 or more: the background stays). */
  moveTo(id: string, index: number) {
    const i = indexOf(this.project, id);
    if (i > 0 && index !== i) this.perform("Move Layer", (p) => moveLayer(p, id, index - i));
  }

  setProject(fields: Partial<Project>, label: string) {
    this.change((p) => ({ ...p, ...fields }), label);
  }

  setLoop(fields: Partial<LoopSettings>, label: string) {
    this.change((p) => ({ ...p, loop: { ...p.loop, ...fields } }), label);
  }

  setGrade(fields: Partial<Grade>, label: string) {
    this.change((p) => ({ ...p, grade: { ...p.grade, ...fields } }), label);
  }

  get lengthLocked() { return this.project.loop.lockedDuration !== undefined; }

  /** Locks the loop at its current length, or lets the solver choose again. */
  setLengthLocked(locked: boolean) {
    const d = this.plan.duration;
    this.perform(locked ? "Lock Length" : "Unlock Length",
      (p) => ({ ...p, loop: { ...p.loop, lockedDuration: locked ? d : undefined } }));
  }

  /** Replaces the whole project as one undo step (a Randomise variation), keeping the selection if it can. */
  replaceProject(next: Project, name: string) {
    this.perform(name, () => next);
    this.fixSelection();
  }
}

export const randomSeed = () => 1 + Math.floor(Math.random() * 0xfffffffe);
