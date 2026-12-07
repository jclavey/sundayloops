// Port of LoopRender/Renderer.swift for the spike: composites a scene's layers
// at a phase with one compute pass, ping-ponging two textures, as the Metal
// renderer does. One submit per frame, like one command buffer per frame.

import { loadWGSL, settingsLayout, pack } from "./wgsl.js";

export class Renderer {
  static async create({ format = "rgba16float", powerPreference = "high-performance" } = {}) {
    if (!navigator.gpu) throw new Error("WebGPU isn't available in this browser");
    const adapter = await navigator.gpu.requestAdapter({ powerPreference });
    if (!adapter) throw new Error("No WebGPU adapter");
    const features = [];
    if (adapter.features.has("timestamp-query")) features.push("timestamp-query");
    const device = await adapter.requestDevice({ requiredFeatures: features });
    const r = new Renderer();
    r.adapter = adapter;
    r.device = device;
    r.format = format;
    r.timestamps = features.includes("timestamp-query");
    r.info = adapter.info ? { vendor: adapter.info.vendor, architecture: adapter.info.architecture,
                              device: adapter.info.device, description: adapter.info.description } : {};
    r.kernels = new Map();
    r.problems = {};
    r.compileErrors = [];
    device.addEventListener("uncapturederror", (e) => r.compileErrors.push(e.error.message));
    return r;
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
    const k = { pipeline, layout: settingsLayout(code), compileMs: performance.now() - t0 };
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
      this.layerBuffers.push({ settings, uniforms });
    }
    this.size = null;
    if (this.timestamps) {
      this.querySet = this.device.createQuerySet({ type: "timestamp", count: 2 });
      this.queryResolve = this.device.createBuffer({ size: 16, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
    }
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
