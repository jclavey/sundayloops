// One export at a time, then the check of the file it wrote (verify.ts):
// every export, since a WebKit or WebView2 update could undo the fixes for
// their quirks. Used by the export sheet and by check mode.

import { invoke } from "@tauri-apps/api/core";
import type { ExportSettings, Project } from "../core/project";
import { loopPlan } from "../core/solver";
import type { Editor } from "../editor/editor.svelte";
import type { Preview } from "../render/preview";
import { onGpuTrouble } from "../render/renderer";
import { exportProblem, type Problem } from "../editor/errors";
import { ExportCancelled, exportProject, type ExportResult } from "./export";
import type { RateControl } from "./rate";
import { judge, verifyExport, type ExportReport, type Verdict } from "./verify";

/** Keeps the computer from sleeping while held (awake.rs counts the holds). */
function keepAwake(on: boolean) {
  invoke("keep_awake", { on }).catch((e) => console.warn("keep_awake", e));
}

export interface ExportOptions {
  /** Fixed rate control, no second pass (calibration). */
  rate?: RateControl;
  /** Also compare every frame with a fresh render (luma PSNR). */
  psnr?: boolean;
  /** And measure banding at these frames (with psnr). */
  bandingFrames?: number[];
  /** Export this rather than the open project (a variant of it). */
  project?: Project;
  /** Who asked: the AI assistant's exports show in the export sheet as its own. */
  by?: "you" | "assistant";
}

/** The export under way, or the last: what the sheet shows of it (an assistant's settings can differ from the editor's). */
export interface ExportJob { path: string; settings: ExportSettings; duration: number; by: "you" | "assistant" }

export interface Finished {
  path: string; result: ExportResult; report: ExportReport | null; verdict: Verdict | null; checkError: string; checkSeconds: number;
}

export class Exporter {
  /** While running: what it's doing. */
  running = $state<{ stage: "export" | "check"; pass: number; frame: number; total: number; started: number } | null>(null);
  /** The last export, until another starts. */
  finished = $state<Finished | null>(null);
  /** Why the last export failed, if it did. */
  error = $state<Problem | null>(null);
  /** The last export was cancelled. */
  cancelled = $state(false);

  /** Forgets the last export's outcome (one the AI assistant reports itself), so the sheet starts afresh. */
  forget() {
    if (this.busy) return;
    this.finished = null;
    this.error = null;
    this.cancelled = false;
  }
  /** The export under way, or the last one. */
  job = $state<ExportJob | null>(null);
  private abort: AbortController | null = null;

  constructor(private editor: Editor, private preview: () => Preview | undefined) {}

  get busy() { return this.running !== null; }

  cancel() { this.abort?.abort(); }

  /** Seconds left, from the export's progress so far ("12s left"). */
  timeLeft(now = performance.now()): string {
    const r = this.running;
    if (!r || r.stage !== "export" || r.total === 0) return "";
    const f = r.frame / r.total;
    if (f < 0.02) return "";
    const left = ((now - r.started) / 1000 / f) * (1 - f);
    return left < 60 ? `${Math.round(left)}s left` : `${Math.floor(left / 60)} min ${Math.round(left % 60)}s left`;
  }

  /** Exports to `path`, then reads the file back and checks it. */
  async run(path: string, opts: ExportOptions = {}): Promise<Finished | undefined> {
    if (this.running) return;
    const project = opts.project ?? this.editor.project;
    const abort = new AbortController();
    this.abort = abort;
    this.job = { path, settings: project.export, duration: loopPlan(project).duration, by: opts.by ?? "you" };
    this.running = { stage: "export", pass: 1, frame: 0, total: 1, started: performance.now() };
    this.finished = null;
    this.error = null;
    this.cancelled = false;
    let gpuLost = false, bytes: number | undefined;
    const stopWatching = onGpuTrouble((t) => { if (t.kind === "lost") gpuLost = true; });
    const release = this.preview()?.hold("Exporting");    // the GPU is the export's while it runs
    keepAwake(true);                          // sleep stalls the GPU and the encoder part way
    try {
      const result = await exportProject(project, this.editor.assets, { rate: opts.rate,
        signal: abort.signal, onProgress: (p) => { if (this.running) this.running = { ...this.running, ...p }; } });
      bytes = result.file.byteLength;
      await invoke("write_file", result.file, { headers: { path: encodeURIComponent(path) } });
      bytes = undefined;
      this.running = { stage: "check", pass: 1, frame: 0, total: result.frames, started: performance.now() };
      let report: ExportReport | null = null, checkError = "", checkSeconds = 0;
      try {
        const written = new Uint8Array(await invoke<ArrayBuffer>("read_file", { path }));
        const t0 = performance.now();
        report = await verifyExport(written, project, { bandingFrames: opts.bandingFrames,
          compare: opts.psnr ? { assets: this.editor.assets, grain: result.rate.grain } : undefined, signal: abort.signal,
          onProgress: (frame, total) => { if (this.running) this.running = { ...this.running, frame, total }; } });
        checkSeconds = (performance.now() - t0) / 1000;
      } catch (e) {
        if (abort.signal.aborted) checkError = "Check cancelled";
        else checkError = `The check couldn't read the file back: ${e instanceof Error ? e.message : e}`;
      }
      const done = { path, result: { ...result, file: new Uint8Array() }, report, verdict: report ? judge(report) : null, checkError, checkSeconds };
      this.finished = done;
      return done;
    } catch (e) {
      if (e instanceof ExportCancelled) this.cancelled = true;
      else this.error = exportProblem(e, { name: path.split(/[\\/]/).pop() ?? path, bytes, gpuLost });
    } finally {
      stopWatching();
      this.running = null;
      this.abort = null;
      release?.();
      keepAwake(false);
    }
  }
}
