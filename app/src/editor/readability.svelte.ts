// The live readability check behind ReadabilityChip: the comfort check
// (brightness for lyrics, flashing) over the whole loop, run in the
// background a moment after edits stop, so dragging a slider doesn't queue
// one check per step. It waits while an export has the GPU.

import { comfortCheck, type ComfortResult } from "../checks/comfort";
import type { Project } from "../core/project";
import { Renderer } from "../render/renderer";
import type { Editor } from "./editor.svelte";

/** Its own small renderer, so it never changes the scene under Randomise's or the assistant's checks. */
let checker: Promise<Renderer> | null = null;

const settle = 700;      // ms after the last change
const retry = 1000;      // ms between looks while paused

export class ReadabilityCheck {
  /** The latest result, for `checked`. */
  result = $state.raw<ComfortResult | null>(null);
  /** The project `result` is for. */
  checked = $state.raw<Project | null>(null);
  /** Why it can't check (no GPU, say). */
  failed = $state("");
  private timer: ReturnType<typeof setTimeout> | undefined;
  private running = false;
  private stopped = false;

  constructor(private editor: Editor, private paused: () => boolean) {}

  /** Whether the shown result is for an earlier version of the project. */
  get stale() { return this.checked !== this.editor.project; }

  /** Checks the project as it is, once edits settle. */
  schedule(delay = settle) {
    clearTimeout(this.timer);
    if (!this.stopped) this.timer = setTimeout(() => void this.run(), delay);
  }

  stop() { this.stopped = true; clearTimeout(this.timer); }

  private async run() {
    if (this.running || this.stopped) return;   // a running check reschedules itself if the project moved on
    if (this.paused()) { this.schedule(retry); return; }
    const editor = this.editor, project = editor.project, plan = editor.plan;
    if (project === this.checked) return;
    this.running = true;
    try {
      const renderer = await (checker ??= Renderer.create("rgba32float"));
      const result = await comfortCheck(renderer, project, plan, editor.assets);
      if (this.stopped) return;
      this.result = result;
      this.checked = project;
      this.failed = "";
    } catch (e) {
      checker = null;
      this.failed = e instanceof Error ? e.message : String(e);
      this.checked = project;
    } finally {
      this.running = false;
      if (!this.stopped && this.editor.project !== this.checked) this.schedule();
    }
  }
}
