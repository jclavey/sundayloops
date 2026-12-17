// Randomise's state (RandomiseState in the Mac app): variations of `base`,
// found in the background with the limits applied (safeRandomiser.ts), each
// shown as it's found.

import { encodeProject } from "../core/file";
import type { Project } from "../core/project";
import type { Scope, Strength } from "../core/randomiser";
import { safeVariations, type Variation } from "../checks/safeRandomiser";
import { keptRenderer } from "../render/renderer";
import type { Editor } from "./editor.svelte";
import { noRejections, type Rejections } from "./randomiseText";
import { projectThumb } from "./thumbs";

export const variationCount = 6;

export interface Item { id: number; variation: Variation; picture: string | null }

const checker = keptRenderer("rgba32float");

export class RandomiseState {
  strength = $state<Strength>("subtle");
  wholeProject = $state(true);
  items = $state.raw<Item[]>([]);
  busy = $state(false);
  /** The tries turned down for this grid, by reason. */
  rejected = $state<Rejections>(noRejections());
  /** How many were kept (counted as found, before their pictures are ready). */
  kept = $state(0);
  base: Project | null = null;
  /** The variation applied from this grid, so picking another replaces it in one undo step. */
  applied = $state.raw<Project | null>(null);
  /** The project as it was when the pane opened, for Reset. */
  opened = $state.raw<Project | null>(null);
  private generation = 0;

  constructor(private editor: Editor) {}

  /** Makes a new grid from the project as it is now. */
  start() {
    const gen = ++this.generation;
    const editor = this.editor, project = editor.project;
    this.base = project;
    this.applied = null;
    this.items = [];
    this.rejected = noRejections();
    this.kept = 0;
    this.busy = true;
    const scope: Scope = this.wholeProject || !editor.layer ? "project" : { layer: editor.layer.id };
    const assets = editor.assets;
    void (async () => {
      try {
        const renderer = await checker();
        let n = 0;
        await safeVariations(project, {
          count: variationCount, strength: this.strength, scope, seed: 1 + Math.floor(Math.random() * 0xfffffffe), renderer, assets,
          keepGoing: () => this.generation === gen,
          onRejected: (why) => { if (this.generation === gen) this.rejected[why]++; },
          onFound: (v) => {
            const id = n++;
            this.kept = n;
            void projectThumb(v.project, assets).then((picture) => {
              if (this.generation === gen) this.items = [...this.items, { id, variation: v, picture }].sort((a, b) => a.id - b.id);
            });
          },
        });
      } finally {
        if (this.generation === gen) this.busy = false;
      }
    })();
  }

  stop() { this.generation++; this.busy = false; }

  /** The pane opened: Reset goes back to this. */
  markOpened() { this.opened = this.editor.project; }

  /** Whether the design has changed since the pane opened. */
  get canReset() { return this.opened !== null && this.editor.project !== this.opened; }

  /** Back to the design as it was when the pane opened (one undo step); the grid stays. */
  reset() {
    if (!this.canReset) return;
    this.editor.replaceProject(this.opened!, "Reset Randomise");
    this.applied = null;
  }

  /** Whether the grid was made from something other than what's open (and wasn't picked from it). */
  get stale() {
    const p = this.editor.project;
    return this.items.length === 0 || (p !== this.base && p !== this.applied);
  }

  apply(item: Item) {
    const editor = this.editor;
    if (!this.base) return;
    if (this.applied && editor.project === this.applied) editor.undo();
    // Reset (back to how it was when the pane opened) counts as unchanged too: picking replaces it as any pick does.
    if (editor.project !== this.base && editor.project !== this.opened && encodeProject(editor.project) !== encodeProject(this.base)) {
      // Changed since the grid was made: make a new one from the project as it is.
      this.start();
      return;
    }
    editor.replaceProject(item.variation.project, "Randomise");
    this.applied = editor.project;
  }
}
