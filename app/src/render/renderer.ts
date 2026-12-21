// The WebGPU renderer for the editor (from the WebGPU spike's renderer.js):
// composites a scene's layers at a phase in one compute pass, ping-ponging two
// textures, one submit per frame. Scenes come from the core (`buildScene`).
//
// `setScene` updates in place: when only settings change (a slider drag) it
// rewrites the layers' settings buffers; when the stack's shape changes (a
// layer added, removed, moved or given another image) it rebuilds the layers,
// keeping compiled kernels and loaded images.

import type { Scene, SceneGrade, SceneLayer } from "../core/scene";
import { loadWGSL, pack, settingsLayout, type Layout } from "./wgsl";
import type { AssetSource } from "../files/assets";
import { imageDecoding, imageTexture, mipBlendTexture } from "./images";

interface Kernel {
  pipeline: GPUComputePipeline;
  layout: Layout;
  images: { binding: number; name: string }[];
  samplerBinding: number | null;
}

interface LayerResources { settings: GPUBuffer; uniforms: GPUBuffer; images: { binding: number; texture: GPUTexture }[] }

/** The bloom images' size: a quarter of the frame's each way. */
const bloomSize = (width: number, height: number): [number, number] => [Math.ceil(width / 4), Math.ceil(height / 4)];

/** GPU time per batch of comfort frames: short enough for the preview to keep its frame rate. */
const comfortBatchMs = 6;
let shared: Promise<GPUDevice> | null = null;
/** Devices the GPU has lost (a driver reset, sleep, an external GPU unplugged): renderers on them can't draw again. */
const lostDevices = new WeakSet<GPUDevice>();
const troubleListeners = new Set<(trouble: GpuTrouble) => void>();

/** The page can't use WebGPU at all (the system's web view doesn't offer it). */
export class NoWebGPUError extends Error {}
/** WebGPU, but no graphics card it can draw with (an old or blocked driver, Remote Desktop, a virtual machine). */
export class NoGraphicsError extends Error {}
/** A layer type's kernel didn't compile: a bug in SundayLoops. */
export class KernelError extends Error { constructor(readonly layerType: string, message: string) { super(message); } }

/** Trouble with the GPU after it started: the device lost, or out of memory. */
export interface GpuTrouble { kind: "lost" | "memory"; detail: string }
/** Calls `fn` when the GPU is lost or runs out of memory. Returns a function that stops. */
export function onGpuTrouble(fn: (trouble: GpuTrouble) => void): () => void {
  troubleListeners.add(fn);
  return () => troubleListeners.delete(fn);
}
const trouble = (t: GpuTrouble) => troubleListeners.forEach((fn) => fn(t));
/** Compiled kernels, by device, then working format and layer type: shared by every renderer on the device. */
const kernelCaches = new WeakMap<GPUDevice, Map<string, Promise<Kernel>>>();

/** IEEE half floats (rgba16float readback) to numbers. */
function halfToFloat(h: number): number {
  const s = h & 0x8000 ? -1 : 1, e = (h >> 10) & 0x1f, f = h & 0x3ff;
  if (e === 0) return s * f * 2 ** -24;
  if (e === 31) return f ? NaN : s * Infinity;
  return s * (1 + f / 1024) * 2 ** (e - 15);
}
/** The GPU in use (vendor and architecture), for the checks' results. */
export let gpuInfo = "";

/**
 * A renderer made when first needed and kept for reuse, made again after the
 * GPU loses its device (so the thumbnails, checks and assistant carry on after
 * Restart Preview).
 */
export function keptRenderer(format: GPUTextureFormat): () => Promise<Renderer> {
  let kept: Promise<Renderer> | null = null;
  return async () => {
    const r = kept && (await kept.catch(() => null));
    if (r && !r.lost) return r;
    kept = Renderer.create(format);
    kept.catch(() => { kept = null; });
    return kept;
  };
}

/** Development only: ?simulate=nowebgpu or noadapter, to see the screens for them. */
function simulated(): string { return new URLSearchParams(location.search).get("simulate") ?? ""; }

export class Renderer {
  readonly device: GPUDevice;
  readonly format: GPUTextureFormat;
  private imageCache = new Map<string, Promise<GPUTexture | null>>();
  private placeholderTexture?: GPUTexture;
  private samplerState?: GPUSampler;
  private gradePipeline?: GPUComputePipeline;
  private gradeUniforms?: GPUBuffer;
  private gradeBindGroups: GPUBindGroup[] = [];
  private grade: SceneGrade | null = null;
  // Bloom (bloom.wgsl), made with the grade pass: two quarter-size textures, ping-ponged.
  private bloomPipelines?: { down: GPUComputePipeline; h: GPUComputePipeline; v: GPUComputePipeline };
  private bloomTextures: GPUTexture[] = [];
  private bloomUniforms: GPUBuffer[] = [];
  private bloomBindGroups: { down: GPUBindGroup[]; h: GPUBindGroup; v: GPUBindGroup } | null = null;

  private layers: SceneLayer[] = [];
  private resources: LayerResources[] = [];
  private kernelFor: Kernel[] = [];
  private textures: GPUTexture[] = [];
  private bindGroups: GPUBindGroup[] = [];
  private size: [number, number] | null = null;
  /** A picture the stack is drawn over, in place of nothing (see setBase). */
  private base: GPUTexture | null = null;
  private bindDirty = true;
  private shapeKey = "";
  // Scenes are numbered as they arrive; a slow rebuild never replaces a newer scene.
  private requested = 0;
  private applied = 0;
  private duration = 1;
  /** Settings members with no value, by layer type (should stay empty). */
  problems: Record<string, string[]> = {};

  private constructor(device: GPUDevice, format: GPUTextureFormat) { this.device = device; this.format = format; }

  /** One GPU device for the app, the discrete GPU where there are two. */
  static async create(format: GPUTextureFormat = "rgba16float"): Promise<Renderer> {
    if (!navigator.gpu || (import.meta.env.DEV && simulated() === "nowebgpu")) throw new NoWebGPUError("WebGPU isn't available (navigator.gpu is missing)");
    shared ??= (async () => {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: "high-performance" });
      if (!adapter || (import.meta.env.DEV && simulated() === "noadapter")) throw new NoGraphicsError("No WebGPU adapter (requestAdapter gave none)");
      gpuInfo = [adapter.info.vendor, adapter.info.architecture, adapter.info.description].filter(Boolean).join(" / ");
      const device = await adapter.requestDevice();
      device.lost.then((info) => {
        console.error("GPU device lost", info.reason, info.message);
        lostDevices.add(device);
        shared = null;
        trouble({ kind: "lost", detail: `GPU device lost (${info.reason}): ${info.message}` });
      });
      device.addEventListener("uncapturederror", (e) => {
        const error = (e as GPUUncapturedErrorEvent).error;
        if (error instanceof GPUOutOfMemoryError) trouble({ kind: "memory", detail: `GPU out of memory: ${error.message}` });
      });
      return device;
    })();
    try {
      return new Renderer(await shared, format);
    } catch (e) {
      shared = null;    // try again next time (the trouble may pass, or the setting change)
      throw e;
    }
  }

  /** True once the GPU has lost this renderer's device: make another. */
  get lost(): boolean { return lostDevices.has(this.device); }

  private get kernels(): Map<string, Promise<Kernel>> {
    let m = kernelCaches.get(this.device);
    if (!m) { m = new Map(); kernelCaches.set(this.device, m); }
    return m;
  }

  /** Compiles a layer type's kernel ahead of use (the Add gallery warms them); resolves when it's ready. */
  async prepare(type: string, entry: string): Promise<void> { await this.kernel(type, entry); }

  private kernel(type: string, entry: string): Promise<Kernel> {
    const key = `${this.format}/${type}`;
    if (!this.kernels.has(key)) this.kernels.set(key, (async () => {
      const code = await loadWGSL(`layer-${type}.wgsl`, { WORKING_FORMAT: this.format });
      const module = this.device.createShaderModule({ code, label: type });
      const errors = (await module.getCompilationInfo()).messages.filter((m) => m.type === "error");
      if (errors.length) throw new KernelError(type, `${type}: ` + errors.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("; "));
      const pipeline = await this.device.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: entry } });
      const images = [...code.matchAll(/@group\(0\)\s*@binding\((\d+)\)\s*var\s+(\w+)\s*:\s*texture_2d<f32>/g)]
        .filter((m) => m[2] !== "src").map((m) => ({ binding: +m[1], name: m[2] }));
      const sampler = code.match(/@group\(0\)\s*@binding\((\d+)\)\s*var\s+imageSampler\s*:\s*sampler/);
      return { pipeline, layout: settingsLayout(code), images, samplerBinding: sampler ? +sampler[1] : null };
    })());
    return this.kernels.get(key)!;
  }

  /** Makes `scene` current, with images from `assets`. */
  async setScene(scene: Scene, assets: AssetSource): Promise<void> {
    const gen = ++this.requested;
    // A layer whose image won't load (its file is missing from the assets) isn't drawn, as buildScene
    // leaves out one with no image chosen; the first layer drawn is then the background, as when hidden.
    const loads = await Promise.all(scene.layers.map(async (l) =>
      (await Promise.all(Object.values(l.values).filter((v) => typeof v === "string").map((v) => this.image(assets, v as string)))).every((t) => t !== null)));
    const layers = scene.layers.filter((_, i) => loads[i]).map((l, i) => ({ ...l, isBackground: i === 0 ? 1 : 0 }));
    const shape = JSON.stringify(layers.map((l) => [l.type, Object.entries(l.values).filter(([, v]) => typeof v === "string")])) + assets.key;
    if (shape === this.shapeKey) {
      // Same stack: new settings only (and the grade pass, the first time it's needed).
      if (scene.grade && !this.gradePipeline) await this.gradeKernel();
      layers.forEach((l, i) => this.device.queue.writeBuffer(this.resources[i].settings, 0, this.packed(this.kernelFor[i], l)));
      this.layers = layers;
      this.duration = scene.duration;
      this.grade = scene.grade;
      this.applied = gen;
      return;
    }
    const kernels = await Promise.all(layers.map((l) => this.kernel(l.type, l.shader)));
    if (scene.grade) await this.gradeKernel();
    const resources: LayerResources[] = [];
    for (const [i, l] of layers.entries()) {
      const k = kernels[i];
      const bytes = this.packed(k, l);
      const settings = this.device.createBuffer({ size: bytes.byteLength, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      this.device.queue.writeBuffer(settings, 0, bytes);
      const uniforms = this.device.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      const images = [];
      for (const img of k.images) {
        if (img.name === "mipBlend") { images.push({ binding: img.binding, texture: mipBlendTexture(this.device) }); continue; }
        const file = l.values[img.name];
        const tex = typeof file === "string" ? await this.image(assets, file) : null;
        images.push({ binding: img.binding, texture: tex ?? this.placeholder() });
      }
      resources.push({ settings, uniforms, images });
    }
    if (gen < this.applied) { resources.forEach((r) => { r.settings.destroy(); r.uniforms.destroy(); }); return; }
    // Swap in only now, so the preview keeps drawing the old stack meanwhile.
    this.applied = gen;
    this.duration = scene.duration;
    this.grade = scene.grade;
    this.resources.forEach((r) => { r.settings.destroy(); r.uniforms.destroy(); });
    this.layers = layers;
    this.kernelFor = kernels;
    this.resources = resources;
    this.shapeKey = shape;
    this.bindDirty = true;
  }

  private packed(k: Kernel, l: SceneLayer): ArrayBuffer {
    const { bytes, problems } = pack(k.layout, l.values);
    if (problems.length) this.problems[l.type] = problems;
    return bytes;
  }

  // Images (ImageTextures.swift): display-encoded RGBA8, premultiplied, mipmapped.
  // Cached by folder and name: an imported image never changes.
  private image(assets: AssetSource, name: string): Promise<GPUTexture | null> {
    const key = `${assets.key}/${name}`;
    if (!this.imageCache.has(key)) {
      // A missing file is tried again next time (it may be imported again under its name).
      const t = this.loadImage(assets, name);
      this.imageCache.set(key, t);
      void t.then((x) => { if (x === null && this.imageCache.get(key) === t) this.imageCache.delete(key); });
    }
    return this.imageCache.get(key)!;
  }

  private async loadImage(assets: AssetSource, name: string): Promise<GPUTexture | null> {
    const blob = await assets.load(name);
    return blob ? imageTexture(this.device, blob) : null;
  }

  /** How images are decoded on this machine (see images.ts). */
  imageDecoding() { return imageDecoding(this.device); }

  /** Every mip level of an image as the renderer loads it, as RGBA8 (for the checks). */
  async imageLevels(assets: AssetSource, name: string): Promise<{ width: number; height: number; data: Uint8Array }[]> {
    const tex = await this.image(assets, name);
    if (!tex) throw new Error(`can't load ${name}`);
    const out = [];
    for (let l = 0; l < tex.mipLevelCount; l++) {
      const w = Math.max(1, tex.width >> l), h = Math.max(1, tex.height >> l), row = Math.ceil((w * 4) / 256) * 256;
      const buf = this.device.createBuffer({ size: row * h, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
      const enc = this.device.createCommandEncoder();
      enc.copyTextureToBuffer({ texture: tex, mipLevel: l }, { buffer: buf, bytesPerRow: row }, [w, h]);
      this.device.queue.submit([enc.finish()]);
      await buf.mapAsync(GPUMapMode.READ);
      const m = new Uint8Array(buf.getMappedRange()), data = new Uint8Array(w * h * 4);
      for (let y = 0; y < h; y++) data.set(m.subarray(y * row, y * row + w * 4), y * w * 4);
      buf.unmap(); buf.destroy();
      out.push({ width: w, height: h, data });
    }
    return out;
  }

  /** Bound for an image setting that isn't drawn (one a choice hides): dark grey, as on the Mac. A layer whose shown
   *  image is empty or missing isn't drawn at all. */
  private placeholder(): GPUTexture {
    if (!this.placeholderTexture) {
      this.placeholderTexture = this.device.createTexture({ size: [1, 1], format: "rgba8unorm", usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
      this.device.queue.writeTexture({ texture: this.placeholderTexture }, new Uint8Array([24, 24, 24, 255]), { bytesPerRow: 4 }, [1, 1]);
    }
    return this.placeholderTexture;
  }

  private sampler(): GPUSampler {
    this.samplerState ??= this.device.createSampler({ magFilter: "linear", minFilter: "linear", mipmapFilter: "linear",
      addressModeU: "clamp-to-edge", addressModeV: "clamp-to-edge" });
    return this.samplerState;
  }

  private targets(width: number, height: number) {
    if (!this.size || this.size[0] !== width || this.size[1] !== height) {
      this.textures.forEach((t) => t.destroy());
      this.textures = [0, 1].map(() => this.device.createTexture({ size: [width, height], format: this.format,
        usage: GPUTextureUsage.STORAGE_BINDING | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC }));
      this.bloomTextures.forEach((t) => t.destroy());
      this.bloomTextures = [0, 1].map(() => this.device.createTexture({ size: bloomSize(width, height), format: this.format,
        usage: GPUTextureUsage.STORAGE_BINDING | GPUTextureUsage.TEXTURE_BINDING }));
      this.size = [width, height];
      this.bindDirty = true;
    }
    if (!this.bindDirty) return;
    // Layer i reads texture (i+1)%2 and writes i%2, as in Renderer.encode.
    this.bindGroups = this.layers.map((_, i) => {
      const k = this.kernelFor[i], r = this.resources[i];
      return this.device.createBindGroup({ layout: k.pipeline.getBindGroupLayout(0), entries: [
        { binding: 0, resource: (i === 0 && this.base ? this.base : this.textures[(i + 1) % 2]).createView() },
        { binding: 1, resource: this.textures[i % 2].createView() },
        { binding: 2, resource: { buffer: r.uniforms } },
        { binding: 3, resource: { buffer: r.settings } },
        ...(k.samplerBinding != null ? [{ binding: k.samplerBinding, resource: this.sampler() }] : []),
        ...r.images.map((im) => ({ binding: im.binding, resource: im.texture.createView() })),
      ] });
    });
    // The grade reads the last layer's texture and writes the other.
    if (this.gradePipeline) {
      this.gradeUniforms ??= this.device.createBuffer({ size: 80, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      this.gradeBindGroups = [0, 1].map((from) => this.device.createBindGroup({ layout: this.gradePipeline!.getBindGroupLayout(0), entries: [
        { binding: 0, resource: this.textures[from].createView() },
        { binding: 1, resource: this.textures[1 - from].createView() },
        { binding: 2, resource: { buffer: this.gradeUniforms! } },
        { binding: 3, resource: this.bloomTextures[0].createView() },
      ] }));
    }
    if (this.bloomPipelines) {
      const bp = this.bloomPipelines, [a, b] = this.bloomTextures;
      if (this.bloomUniforms.length === 0) this.bloomUniforms = [0, 1].map(() =>
        this.device.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST }));
      const group = (pipe: GPUComputePipeline, from: GPUTexture, to: GPUTexture, uni: GPUBuffer) => this.device.createBindGroup({
        layout: pipe.getBindGroupLayout(0), entries: [
          { binding: 0, resource: from.createView() }, { binding: 1, resource: to.createView() }, { binding: 2, resource: { buffer: uni } }] });
      this.bloomBindGroups = {
        down: [0, 1].map((from) => group(bp.down, this.textures[from], a, this.bloomUniforms[0])),
        h: group(bp.h, a, b, this.bloomUniforms[1]),
        v: group(bp.v, b, a, this.bloomUniforms[1]),
      };
    }
    this.bindDirty = false;
  }

  /** The grade pass (grade.wgsl), made the first time a scene has a grade. */
  private async gradeKernel() {
    if (this.gradePipeline) return;
    const code = await loadWGSL("grade.wgsl", { WORKING_FORMAT: this.format });
    const module = this.device.createShaderModule({ code, label: "grade" });
    const errors = (await module.getCompilationInfo()).messages.filter((m) => m.type === "error");
    if (errors.length) throw new Error("grade: " + errors.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("; "));
    const bloomCode = await loadWGSL("bloom.wgsl", { WORKING_FORMAT: this.format });
    const bloom = this.device.createShaderModule({ code: bloomCode, label: "bloom" });
    const bloomErrors = (await bloom.getCompilationInfo()).messages.filter((m) => m.type === "error");
    if (bloomErrors.length) throw new Error("bloom: " + bloomErrors.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("; "));
    const entry = (entryPoint: string) => this.device.createComputePipelineAsync({ layout: "auto", compute: { module: bloom, entryPoint } });
    const [down, h, v] = await Promise.all([entry("bloom_down"), entry("bloom_blur_h"), entry("bloom_blur_v")]);
    this.bloomPipelines = { down, h, v };
    this.gradePipeline = await this.device.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: "grade" } });
    this.bindDirty = true;
  }

  /** Frees this renderer's buffers and textures (the device and others' are kept). */
  release() {
    this.resources.forEach((r) => { r.settings.destroy(); r.uniforms.destroy(); });
    this.textures.forEach((t) => t.destroy());
    this.bloomTextures.forEach((t) => t.destroy());
    this.bloomUniforms.forEach((b) => b.destroy());
    this.bloomTextures = []; this.bloomUniforms = []; this.bloomBindGroups = null;
    this.imageCache.forEach((p) => void p.then((t) => t?.destroy()));
    this.resources = []; this.textures = []; this.layers = []; this.size = null; this.shapeKey = "";
  }

  /**
   * Draws the stack over `tex` from now on, in place of drawing it from
   * nothing: the first layer reads `tex` as what's below it and isn't treated
   * as the background. `tex` is a picture of other layers (from `snapshot`) at
   * the size this renderer draws, in its format; null goes back to normal.
   * The Add gallery draws each layer type over the design this way, without
   * drawing the design again for each.
   */
  setBase(tex: GPUTexture | null) {
    if (tex === this.base) return;
    this.base = tex;
    this.bindDirty = true;
  }

  /** Renders the stack at `phase` into a new texture of its own, kept until the caller destroys it (a base for setBase). */
  snapshot(phase: number, width: number, height: number): GPUTexture | null {
    const enc = this.device.createCommandEncoder();
    const tex = this.encode(phase, width, height, enc);
    if (!tex) return null;
    const copy = this.device.createTexture({ size: [width, height], format: this.format,
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC });
    enc.copyTextureToTexture({ texture: tex }, { texture: copy }, [width, height]);
    this.device.queue.submit([enc.finish()]);
    return copy;
  }

  /**
   * Renders the stack at `phase` and reads it back: RGBA floats, rows from the top (rgba32float or rgba16float
   * renderers). `crop` reads only part of the frame (the Add gallery's closer pictures).
   */
  async readPixels(phase: number, frameWidth: number, frameHeight: number,
    crop?: { x: number; y: number; width: number; height: number }): Promise<Float32Array> {
    const { x, y, width, height } = crop ?? { x: 0, y: 0, width: frameWidth, height: frameHeight };
    const half = this.format === "rgba16float";
    if (!half && this.format !== "rgba32float") throw new Error("readPixels needs an rgba32float or rgba16float renderer");
    const px = half ? 8 : 16;
    const enc = this.device.createCommandEncoder();
    const tex = this.encode(phase, frameWidth, frameHeight, enc);
    if (!tex) throw new Error("nothing to draw");
    const rowBytes = Math.ceil((width * px) / 256) * 256;
    const buf = this.device.createBuffer({ size: rowBytes * height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    enc.copyTextureToBuffer({ texture: tex, origin: [x, y] }, { buffer: buf, bytesPerRow: rowBytes }, [width, height]);
    this.device.queue.submit([enc.finish()]);
    await buf.mapAsync(GPUMapMode.READ);
    const mapped = buf.getMappedRange();
    const out = new Float32Array(width * height * 4);
    if (half) {
      for (let y = 0; y < height; y++) {
        const row = new Uint16Array(mapped, y * rowBytes, width * 4);
        for (let i = 0; i < width * 4; i++) out[y * width * 4 + i] = halfToFloat(row[i]);
      }
    } else {
      const bytes = new Uint8Array(out.buffer), m = new Uint8Array(mapped);
      for (let y = 0; y < height; y++) bytes.set(m.subarray(y * rowBytes, y * rowBytes + width * 16), y * width * 16);
    }
    buf.unmap();
    buf.destroy();
    return out;
  }

  /** Encodes the stack at `phase`; returns the texture holding the result, or null if there's nothing to draw. */
  encode(phase: number, width: number, height: number, encoder: GPUCommandEncoder): GPUTexture | null {
    if (this.layers.length === 0) return null;
    this.targets(width, height);
    this.layers.forEach((_, i) => this.device.queue.writeBuffer(this.resources[i].uniforms, 0, this.layerUniforms(i, phase, width, height)));
    this.writeGrade(width, height);
    const pass = encoder.beginComputePass();
    const out = this.encodePasses(pass, width, height);
    pass.end();
    return out;
  }

  /** LayerUniforms (layer.wgsl) for layer `i` at `phase`: 32 bytes. */
  private layerUniforms(i: number, phase: number, width: number, height: number): ArrayBuffer {
    const l = this.layers[i], u = new ArrayBuffer(32), dv = new DataView(u);
    dv.setFloat32(0, width, true); dv.setFloat32(4, height, true);
    dv.setFloat32(8, phase, true); dv.setFloat32(12, this.duration, true);
    dv.setFloat32(16, l.opacity, true); dv.setUint32(20, l.blendMode, true);
    dv.setUint32(24, l.seed, true); dv.setUint32(28, i === 0 && !this.base ? 1 : 0, true);
    return u;
  }

  private writeGrade(width: number, height: number) {
    if (!this.grade || !this.gradePipeline) return;
    // GradeUniforms (grade.wgsl): two vec4s, size, eight scalars; 80 bytes.
    const g = this.grade, gu = new ArrayBuffer(80), gv = new DataView(gu);
    g.tint.forEach((x, i) => gv.setFloat32(i * 4, x, true));
    g.vignetteColor.forEach((x, i) => gv.setFloat32(16 + i * 4, x, true));
    [width, height, g.brightness, g.contrast, g.saturation, g.tintAmount, g.vignette, g.textSafeAmount]
      .forEach((x, i) => gv.setFloat32(32 + i * 4, x, true));
    gv.setUint32(64, g.textSafeArea, true);
    gv.setFloat32(68, g.bloom ?? 0, true);
    this.device.queue.writeBuffer(this.gradeUniforms!, 0, gu);
    if (g.bloom && g.bloomSigma && this.bloomUniforms.length) {
      // BloomUniforms (bloom.wgsl): sizes, then the blur in quarter-size texels and taps each side.
      const [qw, qh] = bloomSize(width, height), sigma = Math.max((g.bloomSigma * height) / 4, 0.5);
      const down = new Uint32Array([width, height, qw, qh, 0, 0, 0, 0]);
      const blur = new ArrayBuffer(32), bv = new DataView(blur);
      [qw, qh, qw, qh].forEach((x, i) => bv.setUint32(i * 4, x, true));
      bv.setFloat32(16, sigma, true); bv.setUint32(20, Math.min(Math.ceil(3 * sigma), 64), true);
      this.device.queue.writeBuffer(this.bloomUniforms[0], 0, down);
      this.device.queue.writeBuffer(this.bloomUniforms[1], 0, blur);
    }
  }

  /** The layers and the grade, into `pass` (uniforms already written); returns the result's texture. */
  private encodePasses(pass: GPUComputePassEncoder, width: number, height: number): GPUTexture {
    this.layers.forEach((_, i) => {
      pass.setPipeline(this.kernelFor[i].pipeline);
      pass.setBindGroup(0, this.bindGroups[i]);
      pass.dispatchWorkgroups(Math.ceil(width / 16), Math.ceil(height / 16));
    });
    const last = (this.layers.length - 1) % 2;
    if (this.grade && this.gradePipeline) {
      if (this.grade.bloom && this.bloomPipelines && this.bloomBindGroups) {
        const bp = this.bloomPipelines, bg = this.bloomBindGroups, [qw, qh] = bloomSize(width, height);
        const groups = (w: number, h: number) => [Math.ceil(w / 16), Math.ceil(h / 16)] as const;
        pass.setPipeline(bp.down); pass.setBindGroup(0, bg.down[last]); pass.dispatchWorkgroups(...groups(qw, qh));
        pass.setPipeline(bp.h); pass.setBindGroup(0, bg.h); pass.dispatchWorkgroups(...groups(qw, qh));
        pass.setPipeline(bp.v); pass.setBindGroup(0, bg.v); pass.dispatchWorkgroups(...groups(qw, qh));
      }
      pass.setPipeline(this.gradePipeline);
      pass.setBindGroup(0, this.gradeBindGroups[last]);
      pass.dispatchWorkgroups(Math.ceil(width / 16), Math.ceil(height / 16));
    }
    return this.textures[this.grade && this.gradePipeline ? 1 - last : last];
  }

  // MARK: - Many frames, reduced on the GPU (the comfort check)

  private comfortPipeline?: Promise<GPUComputePipeline>;

  /**
   * Renders the stack at each phase and reduces each frame to cells of
   * `block` × `block` pixels: (mean relative luminance, WCAG's red flash
   * measure) per cell, frame-major, as Renderer.comfortCells does on the Mac.
   * Only the cells are read back, once, so WebKit's slow readback costs little.
   * Frames go to the GPU 60 to a submit: each frame's uniforms are copied into
   * place inside the command buffer, from one buffer written up front.
   */
  async comfortCells(phases: number[], width: number, height: number, block: number): Promise<Float32Array> {
    const n = phases.length, cw = Math.floor(width / block), ch = Math.floor(height / block), cells = cw * ch;
    if (this.layers.length === 0 || n === 0) return new Float32Array(n * cells * 2);
    this.targets(width, height);
    this.writeGrade(width, height);
    const pipeline = await (this.comfortPipeline ??= (async () => {
      const code = await loadWGSL("comfort.wgsl");
      const module = this.device.createShaderModule({ code, label: "comfort" });
      const errors = (await module.getCompilationInfo()).messages.filter((m) => m.type === "error");
      if (errors.length) throw new Error("comfort: " + errors.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("; "));
      return this.device.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: "comfort_cells" } });
    })());
    const L = this.layers.length;
    // Per frame: each layer's 32 bytes, then the comfort pass's 16.
    const perFrame = L * 32 + 16;
    const staging = this.device.createBuffer({ size: n * perFrame, usage: GPUBufferUsage.COPY_SRC, mappedAtCreation: true });
    const bytes = new Uint8Array(staging.getMappedRange());
    phases.forEach((phase, f) => {
      for (let i = 0; i < L; i++) bytes.set(new Uint8Array(this.layerUniforms(i, phase, width, height)), f * perFrame + i * 32);
      bytes.set(new Uint8Array(new Uint32Array([block, f * cells, 0, 0]).buffer), f * perFrame + L * 32);
    });
    staging.unmap();
    const params = this.device.createBuffer({ size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    const out = this.device.createBuffer({ size: n * cells * 8, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
    const read = this.device.createBuffer({ size: n * cells * 8, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const groups = new Map<GPUTexture, GPUBindGroup>();
    const group = (tex: GPUTexture) => {
      if (!groups.has(tex)) groups.set(tex, this.device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries: [
        { binding: 0, resource: tex.createView() }, { binding: 1, resource: { buffer: out } }, { binding: 2, resource: { buffer: params } }] }));
      return groups.get(tex)!;
    };
    try {
      // A few milliseconds of GPU work at a time, waiting for each to finish
      // and letting the page run between: queued all at once, a whole loop
      // held up the preview and the window's own drawing (Randomise froze
      // the app). The batch size adapts to how long the last one took.
      let size = 8;
      for (let start = 0, end = 0; start < n; start = end) {
        end = Math.min(start + size, n);
        const t0 = performance.now();
        const enc = this.device.createCommandEncoder();
        for (let f = start; f < end; f++) {
          for (let i = 0; i < L; i++) enc.copyBufferToBuffer(staging, f * perFrame + i * 32, this.resources[i].uniforms, 0, 32);
          enc.copyBufferToBuffer(staging, f * perFrame + L * 32, params, 0, 16);
          const pass = enc.beginComputePass();
          const tex = this.encodePasses(pass, width, height);
          pass.setPipeline(pipeline);
          pass.setBindGroup(0, group(tex));
          pass.dispatchWorkgroups(Math.ceil(cw / 8), Math.ceil(ch / 8));
          pass.end();
        }
        const last = end >= n;
        if (last) enc.copyBufferToBuffer(out, 0, read, 0, n * cells * 8);
        this.device.queue.submit([enc.finish()]);
        if (last) break;
        await this.device.queue.onSubmittedWorkDone();
        const took = performance.now() - t0;
        await new Promise((r) => setTimeout(r, 0));
        size = Math.max(2, Math.min(120, Math.round(size * Math.min(2, comfortBatchMs / Math.max(took, 0.5)))));
      }
      await read.mapAsync(GPUMapMode.READ);
      return new Float32Array(read.getMappedRange().slice(0));
    } finally {
      read.unmap(); [staging, params, out, read].forEach((b) => b.destroy());
    }
  }
}
