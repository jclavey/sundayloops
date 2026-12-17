// The Add gallery's pictures and its live tile. The design is drawn once
// (without the grade) into a kept picture; each tile is one layer drawn over
// that picture, then the grade, so a tile costs one layer however big the
// design is. The tile under the pointer plays live in one canvas: the new
// layer moves over the design held still at the start of its loop.
//
// Two renderers on the app's GPU device, sharing compiled kernels: one makes
// the stills, one at a time; the other plays the live tile.

import type { Scene } from "../core/scene";
import type { AssetSource } from "../files/assets";
import { sampleImage } from "../editor/addGallery";
import { loadWGSL } from "./wgsl";
import { Renderer } from "./renderer";
import { toBytes } from "./thumbnails";

/** The tiles' pictures, in pixels: sharp at about 190 points wide on a Retina screen. */
export const tileSize = { width: 384, height: 216 };

/** The frame a tile is cut from when it shows its layer `zoom` times closer: drawn bigger, and the middle kept. */
export const frameSize = (zoom: number) => ({ width: Math.round(tileSize.width * zoom), height: Math.round(tileSize.height * zoom) });
export function tileCrop(zoom: number) {
  const f = frameSize(zoom);
  return { x: Math.floor((f.width - tileSize.width) / 2), y: Math.floor((f.height - tileSize.height) / 2), ...tileSize };
}
const format: GPUTextureFormat = "rgba16float";
/** The live tile's frame rate: smooth enough to judge motion, light on the GPU next to the preview. */
const liveFps = 30;

// MARK: Sample images (drawn here, so nothing is shipped or saved in a project)

async function drawSample(name: string): Promise<Blob> {
  const w = name === sampleImage.overlay ? 256 : 1280, h = name === sampleImage.overlay ? 256 : 720;
  const c = new OffscreenCanvas(w, h), g = c.getContext("2d")!;
  if (name === sampleImage.overlay) {
    // A soft gold star, keeping its transparency.
    const r = 118, k = 0.45, path = new Path2D();
    for (let i = 0; i < 10; i++) {
      const a = -Math.PI / 2 + (i * Math.PI) / 5, rr = i % 2 ? r * k : r;
      const x = w / 2 + rr * Math.cos(a), y = h / 2 + 6 + rr * Math.sin(a);
      if (i) path.lineTo(x, y); else path.moveTo(x, y);
    }
    path.closePath();
    const fill = g.createRadialGradient(w / 2, h / 2, 8, w / 2, h / 2, r);
    fill.addColorStop(0, "#fff3cf"); fill.addColorStop(0.55, "#e7b85a"); fill.addColorStop(1, "#a8782f");
    g.fillStyle = fill; g.fill(path);
  } else {
    // A dusk sky over hills.
    const sky = g.createLinearGradient(0, 0, 0, h);
    sky.addColorStop(0, "#101a33"); sky.addColorStop(0.55, "#3a3550"); sky.addColorStop(0.8, "#8a5a4a");
    g.fillStyle = sky; g.fillRect(0, 0, w, h);
    const sun = g.createRadialGradient(w * 0.62, h * 0.74, 0, w * 0.62, h * 0.74, h * 0.4);
    sun.addColorStop(0, "#f2c27a"); sun.addColorStop(1, "#f2c27a00");
    g.fillStyle = sun; g.fillRect(0, 0, w, h);
    for (const [y0, col, amp] of [[0.72, "#241f30", 0.06], [0.82, "#16131d", 0.05]] as const) {
      g.beginPath(); g.moveTo(0, h);
      for (let x = 0; x <= w; x += 16) g.lineTo(x, h * y0 + Math.sin(x / w * 5.3 + y0 * 9) * h * amp);
      g.lineTo(w, h); g.closePath(); g.fillStyle = col; g.fill();
    }
  }
  return c.convertToBlob({ type: "image/png" });
}

const samples = new Map<string, Promise<Blob>>();

/** The project's images, plus the gallery's samples. */
export function withSamples(assets: AssetSource): AssetSource {
  return {
    key: `${assets.key}+gallery`, folder: assets.folder,
    load(name) {
      if (name !== sampleImage.overlay && name !== sampleImage.background) return assets.load(name);
      if (!samples.has(name)) samples.set(name, drawSample(name));
      return samples.get(name)!;
    },
    list: () => assets.list(),
  };
}

// MARK: Pictures

export type Base = "design" | "backdrop" | "none";

export class GalleryRenderer {
  private queue: Promise<unknown> = Promise.resolve();
  /** Kept pictures to draw tiles over, by what and how close ("design@2.5"). */
  private bases = new Map<string, GPUTexture>();
  /** The backdrop's pixels at each zoom (it never changes). */
  private backdrops = new Map<number, Float32Array>();
  private cropTexture?: GPUTexture;
  private present?: GPURenderPipeline;
  private sampler?: GPUSampler;
  private live: { raf: number; canvas: HTMLCanvasElement } | null = null;
  private liveGen = 0;

  private constructor(private stills: Renderer, private player: Renderer) {}

  get lost(): boolean { return this.stills.lost || this.player.lost; }

  static async create(): Promise<GalleryRenderer> {
    return new GalleryRenderer(await Renderer.create(format), await Renderer.create(format));
  }

  /** Runs `job` after the stills before it. */
  private serial<T>(job: () => Promise<T>): Promise<T> {
    const next = this.queue.then(job);
    this.queue = next.catch(() => {});
    return next;
  }

  private async keep(which: "design" | "backdrop", zoom: number, scene: Scene, assets: AssetSource) {
    const r = this.stills, { width, height } = frameSize(zoom), key = `${which}@${zoom}`;
    r.setBase(null);
    await r.setScene(scene, assets);
    this.bases.get(key)?.destroy();
    const tex = r.snapshot(0, width, height);
    if (tex) this.bases.set(key, tex); else this.bases.delete(key);
  }

  private base(over: Base, zoom: number): GPUTexture | null {
    return over === "none" ? null : this.bases.get(`${over}@${zoom}`) ?? null;
  }

  /**
   * Draws the design at each zoom the tiles use: `base` (no grade) is kept for
   * the tiles to be drawn over, and `graded` is read back (the tile's part) for
   * comparing tiles with, as is the backdrop. Call again when the design changes.
   */
  setDesign(base: Scene, graded: Scene, backdrop: Scene, assets: AssetSource, zooms: number[]): Promise<Map<number, { design: Float32Array; backdrop: Float32Array }>> {
    return this.serial(async () => {
      const a = withSamples(assets), out = new Map<number, { design: Float32Array; backdrop: Float32Array }>();
      const read = async (scene: Scene, zoom: number) => {
        this.stills.setBase(null);
        await this.stills.setScene(scene, a);
        const f = frameSize(zoom);
        return this.stills.readPixels(0, f.width, f.height, tileCrop(zoom));
      };
      for (const zoom of zooms) {
        if (!this.bases.has(`backdrop@${zoom}`)) await this.keep("backdrop", zoom, backdrop, a);
        if (!this.backdrops.has(zoom)) this.backdrops.set(zoom, await read(backdrop, zoom));
        await this.keep("design", zoom, base, a);
        out.set(zoom, { design: await read(graded, zoom), backdrop: this.backdrops.get(zoom)! });
      }
      return out;
    });
  }

  /**
   * A tile's still: `scene` at the start of its loop, over the kept design or
   * backdrop (or alone), `zoom` times closer. RGBA floats, the tile's size.
   */
  still(scene: Scene, over: Base, assets: AssetSource, zoom = 1): Promise<Float32Array> {
    return this.serial(async () => {
      this.stills.setBase(this.base(over, zoom));
      await this.stills.setScene(scene, withSamples(assets));
      const f = frameSize(zoom);
      return this.stills.readPixels(0, f.width, f.height, tileCrop(zoom));
    });
  }

  // MARK: The live tile

  /** Plays `scene` in `canvas` from the start of its loop, over the kept design or backdrop, `zoom` times closer, until `stop`. */
  async play(canvas: HTMLCanvasElement, scene: Scene, over: Base, assets: AssetSource, zoom: number, onFirstFrame: () => void) {
    this.stop();
    const gen = ++this.liveGen, d = this.player.device;
    if (!this.present) {
      const module = d.createShaderModule({ code: await loadWGSL("output.wgsl") });
      this.present = await d.createRenderPipelineAsync({ layout: "auto",
        vertex: { module, entryPoint: "present_vertex" },
        fragment: { module, entryPoint: "present_fragment", targets: [{ format: navigator.gpu.getPreferredCanvasFormat() }] } });
      this.sampler = d.createSampler({ magFilter: "linear", minFilter: "linear" });
    }
    this.player.setBase(this.base(over, zoom));
    await this.player.setScene(scene, withSamples(assets));
    if (gen !== this.liveGen) return;
    const ctx = canvas.getContext("webgpu");
    if (!ctx) return;
    ctx.configure({ device: d, format: navigator.gpu.getPreferredCanvasFormat(), alphaMode: "opaque", colorSpace: "srgb" });
    const { width, height } = frameSize(zoom), crop = tileCrop(zoom), start = performance.now();
    // A closer tile is drawn bigger and its middle copied out to show.
    if (zoom !== 1) this.cropTexture ??= d.createTexture({ size: [tileSize.width, tileSize.height], format,
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
    let due = 0, first = true, busy = false, bound: GPUTexture | null = null, bind: GPUBindGroup | null = null;
    const tick = (now: number) => {
      if (gen !== this.liveGen) return;
      this.live!.raf = requestAnimationFrame(tick);
      if (busy || now < due) return;
      due = now + 1000 / liveFps - 2;
      const enc = d.createCommandEncoder();
      const drawn = this.player.encode((((now - start) / 1000 / scene.duration) % 1 + 1) % 1, width, height, enc);
      if (!drawn) return;
      let tex = drawn;
      if (zoom !== 1) {
        enc.copyTextureToTexture({ texture: drawn, origin: [crop.x, crop.y] }, { texture: this.cropTexture! }, [crop.width, crop.height]);
        tex = this.cropTexture!;
      }
      if (tex !== bound) {
        bound = tex;
        bind = d.createBindGroup({ layout: this.present!.getBindGroupLayout(0), entries: [
          { binding: 0, resource: tex.createView() }, { binding: 1, resource: this.sampler! }] });
      }
      const pass = enc.beginRenderPass({ colorAttachments: [{ view: ctx.getCurrentTexture().createView(),
        loadOp: "clear", storeOp: "store", clearValue: [0, 0, 0, 1] }] });
      pass.setPipeline(this.present!); pass.setBindGroup(0, bind!); pass.draw(3); pass.end();
      d.queue.submit([enc.finish()]);
      // At most one frame queued, so the live tile never holds up the preview.
      busy = true;
      void d.queue.onSubmittedWorkDone().then(() => {
        busy = false;
        if (first && gen === this.liveGen) { first = false; onFirstFrame(); }
      });
    };
    this.live = { canvas, raf: requestAnimationFrame(tick) };
  }

  stop() {
    this.liveGen++;
    if (this.live) cancelAnimationFrame(this.live.raf);
    this.live = null;
  }
}

/** A still (RGBA floats, display-encoded) as an object URL for an <img>. */
export async function pictureURL(px: Float32Array): Promise<string> {
  const { width, height } = tileSize;
  const canvas = new OffscreenCanvas(width, height);
  canvas.getContext("2d")!.putImageData(new ImageData(toBytes(px, width, height), width, height), 0, 0);
  return URL.createObjectURL(await canvas.convertToBlob({ type: "image/png" }));
}

let shared: Promise<GalleryRenderer> | null = null;
/** The gallery's renderers, made again after the GPU loses its device. */
export async function galleryRenderer(): Promise<GalleryRenderer> {
  const g = shared && (await shared.catch(() => null));
  if (g && !g.lost) return g;
  shared = GalleryRenderer.create();
  shared.catch(() => { shared = null; });
  return shared;
}
/** The app's one gallery renderer, made the first time the gallery opens. */

