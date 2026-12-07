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
  fps: number;
  /** Frames more than 1.5× the median interval in the last half second. */
  late: number;
  /** Display refreshes skipped because the GPU was still busy. */
  skipped: number;
  worstMs: number;
  /** Change to frame done, median and worst of the last 30 changes (ms). */
  changeMs: number | null;
  changeWorstMs: number | null;
}

export class Preview {
  height = 540;
  playing = true;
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
    });
    this.resize.observe(canvas);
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

  stop() { this.stopped = true; this.resize.disconnect(); }

  /** The loop's phase now, 0 to 1. */
  phase(duration: number, now = performance.now()): number {
    return this.playing ? (((now - this.start) / 1000 / duration) % 1 + 1) % 1 : this.pausedPhase;
  }

  setPlaying(on: boolean, duration: number) {
    if (on === this.playing) return;
    if (!on) this.pausedPhase = this.phase(duration);
    else this.start = performance.now() - this.pausedPhase * duration * 1000;
    this.playing = on;
  }

  /** A change was made at `t` (performance.now()); call when its scene is applied. */
  changeApplied(t: number) { this.appliedChanges.push(t); }

  duration = 20;

  private tick(now: number) {
    if (this.stopped) return;
    requestAnimationFrame((t) => this.tick(t));
    if (this.inFlight >= this.maxInFlight) { this.skipped++; return; }
    if (this.last) this.intervals.push(now - this.last);
    this.last = now;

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
    d.queue.onSubmittedWorkDone().then(() => {
      this.inFlight--;
      const done = performance.now();
      for (const t of ts) this.changes.push(done - t);
      if (this.changes.length > 30) this.changes.splice(0, this.changes.length - 30);
    });

    if (now - this.lastStats > 500 && this.intervals.length > 5) {
      const s = [...this.intervals].sort((a, b) => a - b);
      const median = s[Math.floor(s.length / 2)];
      const c = [...this.changes].sort((a, b) => a - b);
      this.onStats({
        fps: 1000 / (this.intervals.reduce((a, b) => a + b, 0) / this.intervals.length),
        late: this.intervals.filter((x) => x > median * 1.5).length,
        skipped: this.skipped,
        worstMs: s[s.length - 1],
        changeMs: c.length ? c[Math.floor(c.length / 2)] : null,
        changeWorstMs: c.length ? c[c.length - 1] : null,
      });
      this.intervals = [];
      this.skipped = 0;
      this.lastStats = now;
    }
  }
}
