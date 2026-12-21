// The live preview: renders the current scene every display frame at the
// preview height (16:9) and draws it letterboxed into the canvas, dithered
// by one code, as PreviewView and Renderer.encodePresent do on the Mac. It
// runs outside Svelte: the editor hands it scenes; it never waits on the UI.
//
// It also measures what step 3 asks: frame pacing, and the time from a change
// (a slider moving) to the GPU finishing the first frame that shows it.

import { loadWGSL } from "./wgsl";
import type { Renderer } from "./renderer";

export interface PreviewStats {
  /** What the preview is doing; the frame figures are for "playing" only. "held": stopped while the app works (`heldFor` says at what). */
  state: "playing" | "paused" | "held";
  /** While held: what for ("Exporting", "Saving"), the latest hold's. */
  heldFor?: string;
  fps: number;
  /** Frames more than 1.5× the median interval in the last half second. */
  late: number;
  /** Display refreshes skipped because the GPU was still busy. */
  skipped: number;
  /** The longest gap between frames, in ms (gaps over a second are counted as stalls instead). */
  worstMs: number;
  /** Gaps over a second: the window hidden or not drawn by the system, or the app blocked. */
  stalls: number;
  /** Change to frame done, median and worst of the last 30 changes (ms). */
  changeMs: number | null;
  /** The last project opened: from opening to its first frame done (ms). */
  openMs: number | null;
  changeWorstMs: number | null;
}

/** The preview's frame rate limit while playing (Hz). */
export const maxPreviewFps = 60;

export class Preview {
  private h = 540;
  get height() { return this.h; }
  set height(v: number) { if (v !== this.h) { this.h = v; this.dirty = true; } }
  playing = true;
  // Holds (see hold): while any is held the preview draws nothing and its phase stands still.
  private holds: { reason: string }[] = [];
  private heldPhase = 0;
  /** True while something holds the preview. */
  get suspended() { return this.holds.length > 0; }
  // While paused, frames are drawn only when something changed.
  private dirty = true;
  /** Called about twice a second. */
  onStats: (s: PreviewStats) => void = () => {};

  private ctx: GPUCanvasContext;
  private pipe!: GPURenderPipeline;
  private sampler: GPUSampler;
  private bind: GPUBindGroup | null = null;
  private boundTexture: GPUTexture | null = null;
  private start = performance.now();
  private pausedPhase = 0;
  private frame = 0;
  private intervals: number[] = [];
  private last = 0;
  /** When the next frame is due while playing (0: draw at the next refresh). */
  private due = 0;
  private lastStats = 0;
  private changes: number[] = [];
  private appliedChanges: number[] = [];
  private stopped = false;
  // At most two frames queued on the GPU, as the Mac app's semaphore allows:
  // otherwise a stack slower than the display queues frames without limit,
  // and every change waits behind them.
  private inFlight = 0;
  private skipped = 0;
  maxInFlight = 2;
  private resize: ResizeObserver;

  private constructor(private canvas: HTMLCanvasElement, private renderer: Renderer) {
    this.ctx = canvas.getContext("webgpu")!;
    this.ctx.configure({ device: renderer.device, format: navigator.gpu.getPreferredCanvasFormat(), alphaMode: "opaque", colorSpace: "srgb" });
    this.sampler = renderer.device.createSampler({ magFilter: "linear", minFilter: "linear" });
    this.resize = new ResizeObserver(() => {
      this.canvas.width = Math.max(1, Math.round(this.canvas.clientWidth * devicePixelRatio));
      this.canvas.height = Math.max(1, Math.round(this.canvas.clientHeight * devicePixelRatio));
      this.dirty = true;
    });
    this.resize.observe(canvas);
    // A hidden window gets no display frames: don't count the gap as a slow frame.
    document.addEventListener("visibilitychange", this.onVisibility);
  }

  static async create(canvas: HTMLCanvasElement, renderer: Renderer): Promise<Preview> {
    const p = new Preview(canvas, renderer);
    const module = renderer.device.createShaderModule({ code: await loadWGSL("output.wgsl") });
    p.pipe = await renderer.device.createRenderPipelineAsync({ layout: "auto",
      vertex: { module, entryPoint: "present_vertex" },
      fragment: { module, entryPoint: "present_fragment", targets: [{ format: navigator.gpu.getPreferredCanvasFormat() }] } });
    requestAnimationFrame((t) => p.tick(t));
    return p;
  }

  private onVisibility = () => { this.last = 0; };

  stop() { this.stopped = true; this.resize.disconnect(); document.removeEventListener("visibilitychange", this.onVisibility); }

  /** Plays the last second and the first second, repeatedly (Check seam). */
  private seam = false;

  /**
   * Stops the preview while the app does something heavy on the GPU or the
   * disk (an export, saving, opening, the assistant's renders and checks), so
   * it doesn't stutter alongside. Its phase, and so the play bar, stands still
   * meanwhile and carries on from there after. Holds are counted: the preview
   * runs again when every one is released. Returns the release (safe to call twice).
   */
  hold(reason: string): () => void {
    const h = { reason };
    if (!this.holds.length) this.heldPhase = this.phase(this.duration);
    this.holds.push(h);
    return () => {
      const i = this.holds.indexOf(h);
      if (i < 0) return;
      this.holds.splice(i, 1);
      if (this.holds.length) return;
      // On from where it stood.
      if (this.playing) this.start = performance.now() - (this.seam ? 0 : this.heldPhase * this.duration * 1000);
      this.dirty = true;
    };
  }

  /** The loop's phase now, 0 to 1. A pure function of the clock: nothing accumulates. */
  phase(duration: number, now = performance.now()): number {
    if (this.holds.length) return this.playing ? this.heldPhase : this.pausedPhase;
    if (!this.playing) return this.pausedPhase;
    const elapsed = (now - this.start) / 1000;
    if (this.seam) {
      const window = Math.min(1, duration / 2);
      const t = (elapsed % (2 * window)) - window;
      return ((t / duration + 1) % 1 + 1) % 1;
    }
    return ((elapsed / duration) % 1 + 1) % 1;
  }

  setPlaying(on: boolean, duration: number) {
    if (on === this.playing) return;
    if (!on) this.pausedPhase = this.phase(duration);
    else if (this.holds.length) this.heldPhase = this.pausedPhase;   // starts from here when released
    else this.start = performance.now() - (this.seam ? 0 : this.pausedPhase * duration * 1000);
    this.playing = on;
    this.dirty = true;
  }

  get checkingSeam() { return this.seam; }

  /** Check seam on or off; turning it on plays. */
  setCheckSeam(on: boolean, duration: number) {
    if (!on && this.seam && this.playing) this.pausedPhase = this.phase(duration);
    this.seam = on;
    this.playing = false;
    this.setPlaying(true, duration);
  }

  /** Shows one phase, paused (the scrubber). */
  scrub(phase: number) {
    this.seam = false;
    this.playing = false;
    this.pausedPhase = Math.min(Math.max(phase, 0), 0.9999);
    this.dirty = true;
  }

  /** A change was made at `t` (performance.now()); call when its scene is applied. */
  changeApplied(t: number, opened = false) { (opened ? this.appliedOpens : this.appliedChanges).push(t); this.dirty = true; }
  private appliedOpens: number[] = [];
  private openMs: number | null = null;

  duration = 20;

  private tick(now: number) {
    if (this.stopped) return;
    requestAnimationFrame((t) => this.tick(t));
    if (this.suspended || !this.playing) {
      // Not timing frames: only state changes are reported.
      this.last = 0; this.intervals = []; this.skipped = 0;
      if (now - this.lastStats > 500) {
        this.lastStats = now;
        const held = this.holds.at(-1)?.reason;
        this.onStats({ state: held !== undefined ? "held" : "paused", ...(held ? { heldFor: held } : {}),
          fps: 0, late: 0, skipped: 0, worstMs: 0, stalls: 0, ...this.changeFigures() });
      }
      if (this.suspended || !this.dirty) return;
    }
    // At most 60 frames a second while playing: the loops are 60 or 30 fps, and
    // drawing every refresh of a 120 Hz screen doubled the GPU's work for nothing.
    // Due times step by 1/60 s, so faster screens (144 Hz) average 60 too.
    // The slot is taken only by a frame that is drawn: one held back because the
    // GPU is busy draws at the next refresh, not the next slot (the Intel GPU fell
    // from 50 to 40 fps at 1080p on a 120 Hz screen when skipped ticks used it).
    const paced = this.playing && !this.suspended;
    if (paced && this.due && now < this.due - 1) return;
    if (this.inFlight >= this.maxInFlight) { this.skipped++; return; }
    this.due = paced ? Math.max((this.due || now) + 1000 / maxPreviewFps, now - 1000 / maxPreviewFps) : 0;
    this.dirty = false;
    if (this.last && this.playing) this.intervals.push(now - this.last);
    this.last = this.playing ? now : 0;

    const d = this.renderer.device;
    const h = this.height, w = Math.round((h * 16) / 9);
    const enc = d.createCommandEncoder();
    const tex = this.renderer.encode(this.phase(this.duration), w, h, enc);
    const pass = enc.beginRenderPass({ colorAttachments: [{ view: this.ctx.getCurrentTexture().createView(),
      loadOp: "clear", storeOp: "store", clearValue: [0, 0, 0, 1] }] });
    if (tex) {
      if (tex !== this.boundTexture) {
        this.boundTexture = tex;
        this.bind = d.createBindGroup({ layout: this.pipe.getBindGroupLayout(0), entries: [
          { binding: 0, resource: tex.createView() }, { binding: 1, resource: this.sampler }] });
      }
      // Letterboxed to 16:9.
      const cw = this.canvas.width, ch = this.canvas.height;
      let vw = cw, vh = cw / (16 / 9);
      if (vh > ch) { vh = ch; vw = ch * (16 / 9); }
      pass.setViewport((cw - vw) / 2, (ch - vh) / 2, vw, vh, 0, 1);
      pass.setPipeline(this.pipe);
      pass.setBindGroup(0, this.bind!);
      pass.draw(3);
    }
    pass.end();
    d.queue.submit([enc.finish()]);
    this.frame++;
    this.inFlight++;
    // Changes whose scene this frame showed: time them to the GPU finishing it.
    const ts = this.appliedChanges.splice(0);
    const opens = this.appliedOpens.splice(0);
    d.queue.onSubmittedWorkDone().then(() => {
      this.inFlight--;
      const done = performance.now();
      for (const t of opens) this.openMs = done - t;
      for (const t of ts) this.changes.push(done - t);
      if (this.changes.length > 30) this.changes.splice(0, this.changes.length - 30);
    });

    if (this.playing && now - this.lastStats > 500 && this.intervals.length > 5) {
      const frames = this.intervals.filter((x) => x <= 1000);
      const stalls = this.intervals.length - frames.length;
      const s = [...frames].sort((a, b) => a - b);
      const median = s[Math.floor(s.length / 2)] ?? 0;
      this.onStats({
        state: "playing",
        fps: frames.length ? 1000 / (frames.reduce((a, b) => a + b, 0) / frames.length) : 0,
        late: frames.filter((x) => x > median * 1.5).length,
        skipped: this.skipped,
        worstMs: s[s.length - 1] ?? 0,
        stalls,
        ...this.changeFigures(),
      });
      this.intervals = [];
      this.skipped = 0;
      this.lastStats = now;
    }
  }

  private changeFigures() {
    const c = [...this.changes].sort((a, b) => a - b);
    return { changeMs: c.length ? c[Math.floor(c.length / 2)] : null, changeWorstMs: c.length ? c[c.length - 1] : null, openMs: this.openMs };
  }
}
