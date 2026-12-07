// Port of LoopRender/Renderer.swift for the spike: composites a scene's layers
// at a phase with one compute pass, ping-ponging two textures, as the Metal
// renderer does. One submit per frame, like one command buffer per frame.

import { loadWGSL, settingsLayout, pack } from "./wgsl.js";

let shared = null;   // { adapter, device, features }
let current = null;  // the latest renderer, released when the next is made

export class Renderer {
  static async create({ format = "rgba16float", powerPreference = "high-performance" } = {}) {
    if (!navigator.gpu) throw new Error("WebGPU isn't available in this browser");
    // One device for every test on the page: iPad Safari stops handing out
    // adapters after a few devices that were never destroyed.
    shared ??= (async () => {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference });
      if (!adapter) throw new Error("No WebGPU adapter");
      const features = [];
      if (adapter.features.has("timestamp-query")) features.push("timestamp-query");
      const device = await adapter.requestDevice({ requiredFeatures: features });
      device.lost.then((info) => {
        shared = null;
        Renderer.lost = { reason: info.reason, message: info.message, at: new Date().toISOString() };
      });
      return { adapter, device, features };
    })().catch((e) => { shared = null; throw e; });
    const { adapter, device, features } = await shared;
    current?.release();
    const r = new Renderer();
    current = r;
    r.adapter = adapter;
    r.device = device;
    r.format = format;
    r.timestamps = features.includes("timestamp-query");
    r.info = adapter.info ? { vendor: adapter.info.vendor, architecture: adapter.info.architecture,
                              device: adapter.info.device, description: adapter.info.description } : {};
    r.kernels = new Map();
    r.problems = {};
    r.compileErrors = [];
    device.onuncapturederror = (e) => r.compileErrors.push(e.error.message);
    return r;
  }

  /// Frees the previous test's textures (the device is shared).
  release() {
    this.textures?.forEach((t) => t.destroy());
    this.textures = null; this.size = null;
  }

  /// One pipeline per layer type, with its settings layout from the WGSL source.
  async kernel(type, shader) {
    if (this.kernels.has(type)) return this.kernels.get(type);
    const code = await loadWGSL(`layer-${type}.wgsl`, { WORKING_FORMAT: this.format });
    const module = this.device.createShaderModule({ code, label: type });
    const info = await module.getCompilationInfo();
    const errors = info.messages.filter((m) => m.type === "error");
    if (errors.length) throw new Error(`${type}: ` + errors.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("; "));
    const t0 = performance.now();
    const pipeline = await this.device.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: shader } });
    // Image settings: texture_2d bindings named after the setting (all but
    // `src`), and the shared sampler, as the Metal renderer binds by name.
    const images = [...code.matchAll(/@group\(0\)\s*@binding\((\d+)\)\s*var\s+(\w+)\s*:\s*texture_2d<f32>/g)]
      .filter((m) => m[2] !== "src").map((m) => ({ binding: +m[1], name: m[2] }));
    const sampler = code.match(/@group\(0\)\s*@binding\((\d+)\)\s*var\s+imageSampler\s*:\s*sampler/);
    const k = { pipeline, layout: settingsLayout(code), images, samplerBinding: sampler ? +sampler[1] : null,
                compileMs: performance.now() - t0 };
    this.kernels.set(type, k);
    return k;
  }

  async prepare(scene) {
    for (const l of scene.layers) await this.kernel(l.type, l.shader);
    this.scene = scene;
    // Per layer: uniforms (32 bytes) and settings, written each frame.
    this.layerBuffers = [];
    for (const l of scene.layers) {
      const k = this.kernels.get(l.type);
      const { bytes, problems } = pack(k.layout, l.values);
      if (problems.length) this.problems[l.type] = problems;
      const settings = this.device.createBuffer({ size: bytes.byteLength, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      this.device.queue.writeBuffer(settings, 0, bytes);
      const uniforms = this.device.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      const images = [];
      for (const img of k.images) {
        const file = l.values[img.name];
        images.push({ binding: img.binding, texture: (file && await this.image(scene.id, file)) || this.placeholder() });
      }
      this.layerBuffers.push({ settings, uniforms, images });
    }
    this.size = null;
    if (this.timestamps) {
      this.querySet = this.device.createQuerySet({ type: "timestamp", count: 2 });
      this.queryResolve = this.device.createBuffer({ size: 16, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
    }
  }

  // -------------------------------------------------------------------------
  // Images (ImageTextures.swift): display-encoded RGBA8 with premultiplied
  // alpha, fully mipmapped. Cached by file.

  async image(sceneId, file) {
    this.imageCache ??= new Map();
    const key = `${sceneId}/${file}`;
    if (!this.imageCache.has(key)) this.imageCache.set(key, this.loadImage(`scenes/${key}`));
    return this.imageCache.get(key);
  }

  async loadImage(url) {
    const r = await fetch(url);
    if (!r.ok) return null;
    // Decoded unpremultiplied, then premultiplied by the copy into the
    // texture, as the Mac draws into a premultiplied sRGB bitmap.
    const bmp = await createImageBitmap(await r.blob(), { premultiplyAlpha: "none", colorSpaceConversion: "default" });
    const w = Math.min(bmp.width, 8192), h = Math.min(bmp.height, 8192);
    const levels = Math.floor(Math.log2(Math.max(w, h))) + 1;
    const d = this.device;
    const tex = d.createTexture({ size: [w, h], format: "rgba8unorm", mipLevelCount: levels,
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC | GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.STORAGE_BINDING });
    d.queue.copyExternalImageToTexture({ source: bmp }, { texture: tex, premultipliedAlpha: true, colorSpace: "srgb" }, [w, h]);
    await this.mipmaps(tex, levels);
    return tex;
  }

  async mipmaps(tex, levels) {
    const d = this.device;
    if (!this.mipPipeline) {
      const module = d.createShaderModule({ code: await loadWGSL("mipmap.wgsl") });
      const errors = (await module.getCompilationInfo()).messages.filter((m) => m.type === "error");
      if (errors.length) throw new Error("mipmap.wgsl: " + errors.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join("; "));
      this.mipPipeline = d.createComputePipeline({ layout: "auto", compute: { module, entryPoint: "mip" } });
    }
    const enc = d.createCommandEncoder();
    for (let l = 1; l < levels; l++) {
      const w = Math.max(1, tex.width >> l), h = Math.max(1, tex.height >> l);
      const pass = enc.beginComputePass();
      pass.setPipeline(this.mipPipeline);
      pass.setBindGroup(0, d.createBindGroup({ layout: this.mipPipeline.getBindGroupLayout(0), entries: [
        { binding: 0, resource: tex.createView({ baseMipLevel: l - 1, mipLevelCount: 1 }) },
        { binding: 1, resource: tex.createView({ baseMipLevel: l, mipLevelCount: 1 }) }] }));
      pass.dispatchWorkgroups(Math.ceil(w / 8), Math.ceil(h / 8));
      pass.end();
    }
    d.queue.submit([enc.finish()]);
  }

  /// A layer with no image, or a missing file: dark grey, as on the Mac.
  placeholder() {
    if (!this._placeholder) {
      this._placeholder = this.device.createTexture({ size: [1, 1], format: "rgba8unorm",
        usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
      this.device.queue.writeTexture({ texture: this._placeholder }, new Uint8Array([24, 24, 24, 255]), { bytesPerRow: 4 }, [1, 1]);
    }
    return this._placeholder;
  }

  sampler() {
    this._sampler ??= this.device.createSampler({ magFilter: "linear", minFilter: "linear", mipmapFilter: "linear",
      addressModeU: "clamp-to-edge", addressModeV: "clamp-to-edge" });
    return this._sampler;
  }

  targets(width, height) {
    if (this.size && this.size[0] === width && this.size[1] === height) return;
    this.textures?.forEach((t) => t.destroy());
    this.textures = [0, 1].map(() => this.device.createTexture({
      size: [width, height], format: this.format,
      usage: GPUTextureUsage.STORAGE_BINDING | GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC,
    }));
    // Layer i reads texture (i+1)%2 and writes i%2, as in Renderer.encode.
    this.bindGroups = this.scene.layers.map((l, i) => {
      const k = this.kernels.get(l.type);
      return this.device.createBindGroup({
        layout: k.pipeline.getBindGroupLayout(0),
        entries: [
          { binding: 0, resource: this.textures[(i + 1) % 2].createView() },
          { binding: 1, resource: this.textures[i % 2].createView() },
          { binding: 2, resource: { buffer: this.layerBuffers[i].uniforms } },
          { binding: 3, resource: { buffer: this.layerBuffers[i].settings } },
          ...(k.samplerBinding != null ? [{ binding: k.samplerBinding, resource: this.sampler() }] : []),
          ...this.layerBuffers[i].images.map((im) => ({ binding: im.binding, resource: im.texture.createView() })),
        ],
      });
    });
    this.size = [width, height];
  }

  /// Encodes the stack at `phase` into `encoder`; returns the texture holding the result.
  encode(phase, width, height, encoder, { timestamp = false } = {}) {
    this.targets(width, height);
    const scene = this.scene;
    const u = new ArrayBuffer(32), dv = new DataView(u);
    scene.layers.forEach((l, i) => {
      dv.setFloat32(0, width, true); dv.setFloat32(4, height, true);
      dv.setFloat32(8, phase, true); dv.setFloat32(12, scene.duration, true);
      dv.setFloat32(16, l.opacity, true); dv.setUint32(20, l.blendMode, true);
      dv.setUint32(24, l.seed, true); dv.setUint32(28, i === 0 ? 1 : 0, true);
      this.device.queue.writeBuffer(this.layerBuffers[i].uniforms, 0, u);
    });
    const desc = {};
    if (timestamp && this.timestamps) {
      desc.timestampWrites = { querySet: this.querySet, beginningOfPassWriteIndex: 0, endOfPassWriteIndex: 1 };
    }
    const pass = encoder.beginComputePass(desc);
    scene.layers.forEach((l, i) => {
      pass.setPipeline(this.kernels.get(l.type).pipeline);
      pass.setBindGroup(0, this.bindGroups[i]);
      pass.dispatchWorkgroups(Math.ceil(width / 16), Math.ceil(height / 16));
    });
    pass.end();
    if (timestamp && this.timestamps) encoder.resolveQuerySet(this.querySet, 0, 2, this.queryResolve, 0);
    return this.textures[(scene.layers.length - 1) % 2];
  }

  /// Renders one frame and reads it back as Float32 RGBA, rows from the top.
  /// Needs format rgba32float.
  async renderPixels(phase, width, height) {
    const enc = this.device.createCommandEncoder();
    const tex = this.encode(phase, width, height, enc);
    const bytesPerRow = width * 16;   // a multiple of 256 for the sizes used
    const buf = this.device.createBuffer({ size: bytesPerRow * height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    enc.copyTextureToBuffer({ texture: tex }, { buffer: buf, bytesPerRow }, [width, height]);
    this.device.queue.submit([enc.finish()]);
    await buf.mapAsync(GPUMapMode.READ);
    const out = new Float32Array(buf.getMappedRange().slice(0));
    buf.destroy();
    return out;
  }

  /// One frame, waited for. GPU time (ms) from timestamps if available, and wall time.
  async timedFrame(phase, width, height) {
    const t0 = performance.now();
    const enc = this.device.createCommandEncoder();
    this.encode(phase, width, height, enc, { timestamp: true });
    let read;
    if (this.timestamps) {
      read = this.device.createBuffer({ size: 16, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
      enc.copyBufferToBuffer(this.queryResolve, 0, read, 0, 16);
    }
    this.device.queue.submit([enc.finish()]);
    await this.device.queue.onSubmittedWorkDone();
    const wall = performance.now() - t0;
    let gpu = null;
    if (read) {
      await read.mapAsync(GPUMapMode.READ);
      const t = new BigUint64Array(read.getMappedRange());
      gpu = Number(t[1] - t[0]) / 1e6;
      read.destroy();
    }
    return { gpu, wall };
  }
}
