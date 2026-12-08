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

let shared: Promise<GPUDevice> | null = null;
/** The GPU in use (vendor and architecture), for the checks' results. */
export let gpuInfo = "";

export class Renderer {
  readonly device: GPUDevice;
  readonly format: GPUTextureFormat;
  private kernels = new Map<string, Promise<Kernel>>();
  private imageCache = new Map<string, Promise<GPUTexture | null>>();
  private placeholderTexture?: GPUTexture;
  private samplerState?: GPUSampler;
  private gradePipeline?: GPUComputePipeline;
  private gradeUniforms?: GPUBuffer;
  private gradeBindGroups: GPUBindGroup[] = [];
  private grade: SceneGrade | null = null;

  private layers: SceneLayer[] = [];
  private resources: LayerResources[] = [];
  private kernelFor: Kernel[] = [];
  private textures: GPUTexture[] = [];
  private bindGroups: GPUBindGroup[] = [];
  private size: [number, number] | null = null;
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
    if (!navigator.gpu) throw new Error("WebGPU isn't available");
    shared ??= (async () => {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: "high-performance" });
      if (!adapter) throw new Error("No WebGPU adapter");
      gpuInfo = [adapter.info.vendor, adapter.info.architecture, adapter.info.description].filter(Boolean).join(" / ");
      const device = await adapter.requestDevice();
      device.lost.then((info) => { console.error("GPU device lost", info.reason, info.message); shared = null; });
      return device;
    })();
    return new Renderer(await shared, format);
  }

  private kernel(type: string, entry: string): Promise<Kernel> {
    if (!this.kernels.has(type)) this.kernels.set(type, (async () => {
      const code = await loadWGSL(`layer-${type}.wgsl`, { WORKING_FORMAT: this.format });
      const module = this.device.createShaderModule({ code, label: type });
      const errors = (await module.getCompilationInfo()).messages.filter((m) => m.type === "error");
      if (errors.length) throw new Error(`${type}: ` + errors.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("; "));
      const pipeline = await this.device.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: entry } });
      const images = [...code.matchAll(/@group\(0\)\s*@binding\((\d+)\)\s*var\s+(\w+)\s*:\s*texture_2d<f32>/g)]
        .filter((m) => m[2] !== "src").map((m) => ({ binding: +m[1], name: m[2] }));
      const sampler = code.match(/@group\(0\)\s*@binding\((\d+)\)\s*var\s+imageSampler\s*:\s*sampler/);
      return { pipeline, layout: settingsLayout(code), images, samplerBinding: sampler ? +sampler[1] : null };
    })());
    return this.kernels.get(type)!;
  }

  /** Makes `scene` current, with images from `assets`. */
  async setScene(scene: Scene, assets: AssetSource): Promise<void> {
    const gen = ++this.requested;
    const layers = scene.layers;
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
    if (!this.imageCache.has(key)) this.imageCache.set(key, this.loadImage(assets, name));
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

  /** A layer with no image, or a missing file: dark grey, as on the Mac. */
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
      this.size = [width, height];
      this.bindDirty = true;
    }
    if (!this.bindDirty) return;
    // Layer i reads texture (i+1)%2 and writes i%2, as in Renderer.encode.
    this.bindGroups = this.layers.map((_, i) => {
      const k = this.kernelFor[i], r = this.resources[i];
      return this.device.createBindGroup({ layout: k.pipeline.getBindGroupLayout(0), entries: [
        { binding: 0, resource: this.textures[(i + 1) % 2].createView() },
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
      ] }));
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
    this.gradePipeline = await this.device.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: "grade" } });
    this.bindDirty = true;
  }

  /** Frees this renderer's buffers and textures (the device and others' are kept). */
  release() {
    this.resources.forEach((r) => { r.settings.destroy(); r.uniforms.destroy(); });
    this.textures.forEach((t) => t.destroy());
    this.imageCache.forEach((p) => void p.then((t) => t?.destroy()));
    this.resources = []; this.textures = []; this.layers = []; this.size = null; this.shapeKey = "";
  }

  /** Renders the stack at `phase` and reads it back: RGBA, rows from the top (for the checks; needs an rgba32float renderer). */
  async readPixels(phase: number, width: number, height: number): Promise<Float32Array> {
    if (this.format !== "rgba32float") throw new Error("readPixels needs an rgba32float renderer");
    const enc = this.device.createCommandEncoder();
    const tex = this.encode(phase, width, height, enc);
    if (!tex) throw new Error("nothing to draw");
    const rowBytes = Math.ceil((width * 16) / 256) * 256;
    const buf = this.device.createBuffer({ size: rowBytes * height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    enc.copyTextureToBuffer({ texture: tex }, { buffer: buf, bytesPerRow: rowBytes }, [width, height]);
    this.device.queue.submit([enc.finish()]);
    await buf.mapAsync(GPUMapMode.READ);
    const mapped = new Uint8Array(buf.getMappedRange());
    const out = new Float32Array(width * height * 4);
    const bytes = new Uint8Array(out.buffer);
    for (let y = 0; y < height; y++) bytes.set(mapped.subarray(y * rowBytes, y * rowBytes + width * 16), y * width * 16);
    buf.unmap();
    buf.destroy();
    return out;
  }

  /** Encodes the stack at `phase`; returns the texture holding the result, or null if there's nothing to draw. */
  encode(phase: number, width: number, height: number, encoder: GPUCommandEncoder): GPUTexture | null {
    if (this.layers.length === 0) return null;
    this.targets(width, height);
    const u = new ArrayBuffer(32), dv = new DataView(u);
    this.layers.forEach((l, i) => {
      dv.setFloat32(0, width, true); dv.setFloat32(4, height, true);
      dv.setFloat32(8, phase, true); dv.setFloat32(12, this.duration, true);
      dv.setFloat32(16, l.opacity, true); dv.setUint32(20, l.blendMode, true);
      dv.setUint32(24, l.seed, true); dv.setUint32(28, i === 0 ? 1 : 0, true);
      this.device.queue.writeBuffer(this.resources[i].uniforms, 0, u);
    });
    const pass = encoder.beginComputePass();
    this.layers.forEach((_, i) => {
      pass.setPipeline(this.kernelFor[i].pipeline);
      pass.setBindGroup(0, this.bindGroups[i]);
      pass.dispatchWorkgroups(Math.ceil(width / 16), Math.ceil(height / 16));
    });
    const last = (this.layers.length - 1) % 2;
    if (this.grade && this.gradePipeline) {
      // GradeUniforms (grade.wgsl): two vec4s, size, seven scalars; 80 bytes.
      const g = this.grade, gu = new ArrayBuffer(80), gv = new DataView(gu);
      g.tint.forEach((x, i) => gv.setFloat32(i * 4, x, true));
      g.vignetteColor.forEach((x, i) => gv.setFloat32(16 + i * 4, x, true));
      [width, height, g.brightness, g.contrast, g.saturation, g.tintAmount, g.vignette, g.textSafeAmount]
        .forEach((x, i) => gv.setFloat32(32 + i * 4, x, true));
      gv.setUint32(64, g.textSafeArea, true);
      this.device.queue.writeBuffer(this.gradeUniforms!, 0, gu);
      pass.setPipeline(this.gradePipeline);
      pass.setBindGroup(0, this.gradeBindGroups[last]);
      pass.dispatchWorkgroups(Math.ceil(width / 16), Math.ceil(height / 16));
    }
    pass.end();
    return this.textures[this.grade && this.gradePipeline ? 1 - last : last];
  }
}
