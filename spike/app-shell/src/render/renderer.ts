// The WebGPU renderer for the editor (from the WebGPU spike's renderer.js):
// composites a scene's layers at a phase in one compute pass, ping-ponging two
// textures, one submit per frame. Scenes come from the core (`buildScene`).
//
// `setScene` updates in place: when only settings change (a slider drag) it
// rewrites the layers' settings buffers; when the stack's shape changes (a
// layer added, removed, moved or given another image) it rebuilds the layers,
// keeping compiled kernels and loaded images.

import type { Scene, SceneLayer } from "../core/scene";
import { loadWGSL, pack, settingsLayout, type Layout } from "./wgsl";
import type { AssetSource } from "../files/assets";

interface Kernel {
  pipeline: GPUComputePipeline;
  layout: Layout;
  images: { binding: number; name: string }[];
  samplerBinding: number | null;
}

interface LayerResources { settings: GPUBuffer; uniforms: GPUBuffer; images: { binding: number; texture: GPUTexture }[] }

/** The layer types that have WGSL kernels in the spike. */
export const renderableTypes = new Set(["gradient", "snow", "embers", "sprites"]);

let shared: Promise<GPUDevice> | null = null;

export class Renderer {
  readonly device: GPUDevice;
  readonly format: GPUTextureFormat;
  private kernels = new Map<string, Promise<Kernel>>();
  private imageCache = new Map<string, Promise<GPUTexture | null>>();
  private placeholderTexture?: GPUTexture;
  private samplerState?: GPUSampler;
  private mipPipeline?: Promise<GPUComputePipeline>;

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
      const device = await adapter.requestDevice();
      device.lost.then((info) => { console.error("GPU device lost", info.reason, info.message); shared = null; });
      return device;
    })();
    return new Renderer(await shared, format);
  }

  /** Only the layers this renderer can draw (the spike has four types). */
  static renderable(scene: Scene): Scene {
    return { ...scene, layers: scene.layers.filter((l) => renderableTypes.has(l.type)) };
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
    const layers = Renderer.renderable(scene).layers;
    const shape = JSON.stringify(layers.map((l) => [l.type, Object.entries(l.values).filter(([, v]) => typeof v === "string")])) + assets.key;
    if (shape === this.shapeKey) {
      // Same stack: new settings only.
      layers.forEach((l, i) => this.device.queue.writeBuffer(this.resources[i].settings, 0, this.packed(this.kernelFor[i], l)));
      this.layers = layers;
      this.duration = scene.duration;
      this.applied = gen;
      return;
    }
    const kernels = await Promise.all(layers.map((l) => this.kernel(l.type, l.shader)));
    const resources: LayerResources[] = [];
    for (const [i, l] of layers.entries()) {
      const k = kernels[i];
      const bytes = this.packed(k, l);
      const settings = this.device.createBuffer({ size: bytes.byteLength, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      this.device.queue.writeBuffer(settings, 0, bytes);
      const uniforms = this.device.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      const images = [];
      for (const img of k.images) {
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
    if (!blob) return null;
    let bmp: ImageBitmap;
    try { bmp = await createImageBitmap(blob, { premultiplyAlpha: "none", colorSpaceConversion: "default" }); } catch { return null; }
    const w = Math.min(bmp.width, 8192), h = Math.min(bmp.height, 8192);
    const levels = Math.floor(Math.log2(Math.max(w, h))) + 1;
    const tex = this.device.createTexture({ size: [w, h], format: "rgba8unorm", mipLevelCount: levels,
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.STORAGE_BINDING });
    this.device.queue.copyExternalImageToTexture({ source: bmp }, { texture: tex, premultipliedAlpha: true, colorSpace: "srgb" }, [w, h]);
    await this.mipmaps(tex, levels);
    return tex;
  }

  /** Area-weighted, as Metal's generateMipmaps (see mipmap.wgsl). */
  private async mipmaps(tex: GPUTexture, levels: number) {
    const d = this.device;
    this.mipPipeline ??= (async () => {
      const module = d.createShaderModule({ code: await loadWGSL("mipmap.wgsl") });
      return d.createComputePipeline({ layout: "auto", compute: { module, entryPoint: "mip" } });
    })();
    const pipe = await this.mipPipeline;
    const enc = d.createCommandEncoder();
    for (let l = 1; l < levels; l++) {
      const w = Math.max(1, tex.width >> l), h = Math.max(1, tex.height >> l);
      const pass = enc.beginComputePass();
      pass.setPipeline(pipe);
      pass.setBindGroup(0, d.createBindGroup({ layout: pipe.getBindGroupLayout(0), entries: [
        { binding: 0, resource: tex.createView({ baseMipLevel: l - 1, mipLevelCount: 1 }) },
        { binding: 1, resource: tex.createView({ baseMipLevel: l, mipLevelCount: 1 }) }] }));
      pass.dispatchWorkgroups(Math.ceil(w / 8), Math.ceil(h / 8));
      pass.end();
    }
    d.queue.submit([enc.finish()]);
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
    this.bindDirty = false;
  }

  /** Frees this renderer's buffers and textures (the device and others' are kept). */
  release() {
    this.resources.forEach((r) => { r.settings.destroy(); r.uniforms.destroy(); });
    this.textures.forEach((t) => t.destroy());
    this.imageCache.forEach((p) => void p.then((t) => t?.destroy()));
    this.resources = []; this.textures = []; this.layers = []; this.size = null; this.shapeKey = "";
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
    pass.end();
    return this.textures[(this.layers.length - 1) % 2];
  }
}
