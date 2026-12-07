// The spike's checks: hash agreement, parity with Metal, the loop join,
// render speed, preview smoothness and export.

import { Renderer } from "./renderer.js";
import { loadWGSL } from "./wgsl.js";
import { mp4 } from "./mp4.js";

export async function loadScene(name) {
  const scene = await (await fetch(`scenes/${name}/scene.json`)).json();
  scene.id = name;
  return scene;
}

async function renderer(scene, format) {
  const r = await Renderer.create({ format });
  await r.prepare(scene);
  return r;
}

const median = (a) => { const s = [...a].sort((x, y) => x - y); return s[Math.floor(s.length / 2)]; };
const pct = (a, p) => { const s = [...a].sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(s.length * p))]; };
const r3 = (x) => x == null ? null : Math.round(x * 1000) / 1000;

// ---------------------------------------------------------------------------

function hmix(x) {
  x = (x ^ (x >>> 16)) >>> 0; x = Math.imul(x, 0x7feb352d) >>> 0;
  x = (x ^ (x >>> 15)) >>> 0; x = Math.imul(x, 0x846ca68b) >>> 0;
  return (x ^ (x >>> 16)) >>> 0;
}
const hash4 = (a, b, c, d) => hmix((hmix((hmix((hmix(a) ^ b) >>> 0) ^ c) >>> 0) ^ d) >>> 0);

/// GPU hash against the CPU one (as the Swift hash agreement test does).
export async function hashCheck() {
  const r = await Renderer.create();
  const code = (await loadWGSL("common.wgsl")) + `
@group(0) @binding(0) var<storage, read> inp: array<vec4u>;
@group(0) @binding(1) var<storage, read_write> outp: array<u32>;
@compute @workgroup_size(64) fn probe(@builtin(global_invocation_id) id: vec3u) {
  let v = inp[id.x]; outp[id.x] = hash4(v.x, v.y, v.z, v.w);
}`;
  const d = r.device, n = 4096;
  const input = new Uint32Array(n * 4);
  for (let i = 0; i < input.length; i++) input[i] = (Math.random() * 2 ** 32) >>> 0;
  input.set([0, 0, 0, 0, 0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff], 0);
  const pipe = d.createComputePipeline({ layout: "auto", compute: { module: d.createShaderModule({ code }), entryPoint: "probe" } });
  const inBuf = d.createBuffer({ size: input.byteLength, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
  d.queue.writeBuffer(inBuf, 0, input);
  const outBuf = d.createBuffer({ size: n * 4, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
  const read = d.createBuffer({ size: n * 4, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  const enc = d.createCommandEncoder();
  const pass = enc.beginComputePass();
  pass.setPipeline(pipe);
  pass.setBindGroup(0, d.createBindGroup({ layout: pipe.getBindGroupLayout(0), entries: [
    { binding: 0, resource: { buffer: inBuf } }, { binding: 1, resource: { buffer: outBuf } }] }));
  pass.dispatchWorkgroups(n / 64);
  pass.end();
  enc.copyBufferToBuffer(outBuf, 0, read, 0, n * 4);
  d.queue.submit([enc.finish()]);
  await read.mapAsync(GPUMapMode.READ);
  const gpu = new Uint32Array(read.getMappedRange());
  let mismatches = 0;
  for (let i = 0; i < n; i++) if (gpu[i] !== hash4(input[i * 4], input[i * 4 + 1], input[i * 4 + 2], input[i * 4 + 3])) mismatches++;
  return { inputs: n, mismatches, ok: mismatches === 0, adapter: r.info };
}

// ---------------------------------------------------------------------------

function compare(a, b) {
  let max = 0, sum = 0, over1 = 0, overHalf = 0, worst = -1;
  const pixels = a.length / 4;
  for (let p = 0; p < pixels; p++) {
    let m = 0;
    for (let c = 0; c < 3; c++) m = Math.max(m, Math.abs(a[p * 4 + c] - b[p * 4 + c]));
    sum += m;
    if (m > max) { max = m; worst = p; }
    if (m > 1 / 255) over1++;
    if (m > 0.5 / 255) overHalf++;
  }
  return { maxAbs: max, maxCodes: r3(max * 255), meanCodes: r3((sum / pixels) * 255),
           pixelsOverHalfCode: overHalf, pixelsOverOneCode: over1, pixels, worstPixel: worst };
}

/// WebGPU against Metal's 32-bit float reference frames.
export async function parity(scene, post) {
  const r = await renderer(scene, "rgba32float");
  const out = { adapter: r.info, settingsProblems: r.problems, frames: [] };
  for (const ref of scene.references) {
    const metal = new Float32Array(await (await fetch(`scenes/${scene.id}/${ref.file}`)).arrayBuffer());
    const web = await r.renderPixels(ref.phase, ref.width, ref.height);
    const c = compare(web, metal);
    c.phase = ref.phase;
    if (c.worstPixel >= 0) {
      const x = c.worstPixel % ref.width, y = Math.floor(c.worstPixel / ref.width), i = c.worstPixel * 4;
      c.worst = { x, y, web: [...web.slice(i, i + 3)].map(r3), metal: [...metal.slice(i, i + 3)].map(r3) };
    }
    out.frames.push(c);
    await post(`png/${scene.id}-${ref.phase.toFixed(4)}.png`, await toPNG(web, ref.width, ref.height));
  }
  return out;
}

async function toPNG(px, w, h) {
  const c = new OffscreenCanvas(w, h);
  const ctx = c.getContext("2d");
  const img = ctx.createImageData(w, h);
  for (let i = 0; i < w * h; i++) {
    for (let k = 0; k < 3; k++) img.data[i * 4 + k] = Math.round(Math.min(1, Math.max(0, px[i * 4 + k])) * 255);
    img.data[i * 4 + 3] = 255;
  }
  ctx.putImageData(img, 0, 0);
  return await c.convertToBlob({ type: "image/png" });
}

/// Phase 1 must equal phase 0, and the step across the join must look like
/// any other step.
export async function loopCheck(scene) {
  const r = await renderer(scene, "rgba32float");
  const w = 960, h = 540, n = scene.frameCount;
  const p0 = await r.renderPixels(0, w, h);
  const p1 = await r.renderPixels(1, w, h);
  const join = compare(await r.renderPixels((n - 1) / n, w, h), p0);
  const steps = [];
  for (const f of [1, Math.floor(n / 3), Math.floor((2 * n) / 3)]) {
    steps.push(compare(await r.renderPixels(f / n, w, h), await r.renderPixels((f - 1) / n, w, h)).meanCodes);
  }
  const ends = compare(p1, p0);
  return { phase1EqualsPhase0: ends.maxAbs === 0, phase1VsPhase0: ends, joinStepMeanCodes: join.meanCodes,
           otherStepsMeanCodes: steps, joinOK: join.meanCodes <= 2 * Math.max(...steps) + 1e-3 };
}

// ---------------------------------------------------------------------------

/// GPU time per frame (as `looptool bench`) and queued throughput.
export async function bench(scene, { batch = 240, heights = [360, 540, 720, 1080] } = {}) {
  const r = await renderer(scene, "rgba16float");
  const out = { adapter: r.info, timestampQuery: r.timestamps, batch, sizes: [] };
  for (const height of heights) {
    const width = (height * 16) / 9;
    const gpu = [], wall = [];
    for (let i = 0; i < 60; i++) {
      const t = await r.timedFrame(i / 60, width, height);
      if (i >= 5) { if (t.gpu != null) gpu.push(t.gpu); wall.push(t.wall); }
    }
    // Queued: frames submitted back to back, in batches of `batch` (all 240 at
    // once is over 3 s of queued work at 1080p on slower GPUs). Each batch
    // waits for the one before last, so the queue never runs dry.
    const n = 240;
    const t0 = performance.now();
    let previous = Promise.resolve();
    for (let i = 0; i < n; i += batch) {
      for (let j = i; j < Math.min(n, i + batch); j++) {
        const enc = r.device.createCommandEncoder();
        r.encode(j / n, width, height, enc);
        r.device.queue.submit([enc.finish()]);
      }
      await previous;
      previous = r.device.queue.onSubmittedWorkDone();
    }
    await r.device.queue.onSubmittedWorkDone();
    const queued = (performance.now() - t0) / n;
    out.sizes.push({ width, height,
      gpuMedianMs: r3(gpu.length ? median(gpu) : null), gpuWorstMs: r3(gpu.length ? Math.max(...gpu) : null),
      waitedWallMedianMs: r3(median(wall)), queuedMsPerFrame: r3(queued), queuedFps: Math.round(1000 / queued) });
  }
  out.compileMs = Object.fromEntries([...r.kernels].map(([k, v]) => [k, Math.round(v.compileMs)]));
  return out;
}

/// The preview: render at the preview size every display frame, draw it into
/// the canvas, and record how evenly frames arrive.
export async function preview(scene, canvas, { seconds = 6, heights = [360, 540, 720] } = {}) {
  const r = await renderer(scene, "rgba16float");
  const d = r.device;
  const ctx = canvas.getContext("webgpu");
  const format = navigator.gpu.getPreferredCanvasFormat();
  ctx.configure({ device: d, format, alphaMode: "opaque", colorSpace: "srgb" });
  const code = await loadWGSL("output.wgsl");
  const module = d.createShaderModule({ code });
  const pipe = d.createRenderPipeline({ layout: "auto",
    vertex: { module, entryPoint: "present_vertex" },
    fragment: { module, entryPoint: "present_fragment", targets: [{ format }] } });
  const sampler = d.createSampler({ magFilter: "linear", minFilter: "linear" });
  const out = { adapter: r.info, canvas: [canvas.width, canvas.height], devicePixelRatio: devicePixelRatio, runs: [] };
  for (const height of heights) {
    const width = (height * 16) / 9;
    const intervals = [], cpu = [];
    let last = null, bind = null, tex = null;
    const start = performance.now();
    await new Promise((done) => {
      function frame(now) {
        const c0 = performance.now();
        // The first second is warm-up (tab activation, first pipelines): not counted.
        if (last != null && now - start > 1000) intervals.push(now - last);
        last = now;
        const phase = ((now - start) / 1000 / scene.duration) % 1;
        const enc = d.createCommandEncoder();
        const t = r.encode(phase, width, height, enc);
        if (t !== tex) {
          tex = t;
          bind = d.createBindGroup({ layout: pipe.getBindGroupLayout(0), entries: [
            { binding: 0, resource: t.createView() }, { binding: 1, resource: sampler }] });
        }
        const pass = enc.beginRenderPass({ colorAttachments: [{ view: ctx.getCurrentTexture().createView(),
          loadOp: "clear", storeOp: "store", clearValue: [0, 0, 0, 1] }] });
        // Letterbox to 16:9, as Renderer.encodePresent does.
        const cw = canvas.width, ch = canvas.height;
        let vw = cw, vh = cw / (16 / 9);
        if (vh > ch) { vh = ch; vw = ch * (16 / 9); }
        pass.setViewport((cw - vw) / 2, (ch - vh) / 2, vw, vh, 0, 1);
        pass.setPipeline(pipe);
        pass.setBindGroup(0, bind);
        pass.draw(3);
        pass.end();
        d.queue.submit([enc.finish()]);
        cpu.push(performance.now() - c0);
        if (now - start < (seconds + 1) * 1000) requestAnimationFrame(frame); else done();
      }
      requestAnimationFrame(frame);
    });
    // Let the queue drain so the next size starts clean.
    await d.queue.onSubmittedWorkDone();
    const refresh = median(intervals);
    out.runs.push({ height, frames: intervals.length + 1, fps: r3(1000 / (intervals.reduce((a, b) => a + b, 0) / intervals.length)),
      medianIntervalMs: r3(refresh), p99IntervalMs: r3(pct(intervals, 0.99)), maxIntervalMs: r3(Math.max(...intervals)),
      late: intervals.filter((x) => x > refresh * 1.5).length, cpuMsPerFrame: r3(median(cpu)) });
  }
  return out;
}

// ---------------------------------------------------------------------------

/// Reading frames back to the CPU, as wgpu-bench's readback does: one 1080p
/// frame (render, copy, map; median of 20 after 3 warm-up), and every frame
/// of the loop at 192x108 (as the brightness and flashing checks render it),
/// read back in batches of 60.
export async function readback(scene) {
  const r = await renderer(scene, "rgba16float");
  const d = r.device;
  const full = [];
  for (let i = 0; i < 23; i++) {
    const t0 = performance.now();
    const enc = d.createCommandEncoder();
    const tex = r.encode(i / 23, 1920, 1080, enc);
    const buf = d.createBuffer({ size: 1920 * 8 * 1080, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    enc.copyTextureToBuffer({ texture: tex }, { buffer: buf, bytesPerRow: 1920 * 8 }, [1920, 1080]);
    d.queue.submit([enc.finish()]);
    await buf.mapAsync(GPUMapMode.READ);
    const bytes = new Uint8Array(buf.getMappedRange().slice(0));
    buf.destroy();
    if (bytes.length && i >= 3) full.push(performance.now() - t0);
  }
  const n = scene.frameCount, w = 192, h = 108, frame = w * 8 * h, batch = 60;
  const buf = d.createBuffer({ size: frame * batch, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  let sum = 0;
  const t0 = performance.now();
  for (let i = 0; i < n; i += batch) {
    const count = Math.min(batch, n - i);
    for (let j = 0; j < count; j++) {
      const enc = d.createCommandEncoder();
      const tex = r.encode((i + j) / n, w, h, enc);
      enc.copyTextureToBuffer({ texture: tex }, { buffer: buf, offset: frame * j, bytesPerRow: w * 8 }, [w, h]);
      d.queue.submit([enc.finish()]);
    }
    await buf.mapAsync(GPUMapMode.READ);
    const bytes = new Uint8Array(buf.getMappedRange(), 0, frame * count);
    for (let k = 0; k < bytes.length; k += 4096) sum = (sum * 31 + bytes[k]) >>> 0;
    buf.unmap();
  }
  const loopMs = performance.now() - t0;
  buf.destroy();
  return { adapter: r.info, fullFrame1080pMedianMs: r3(median(full)), smallLoopFrames: n, smallLoopMs: r3(loopMs),
           smallLoopMsPerFrame: r3(loopMs / n), checksum: sum };
}

/// Export as the Mac app does: 16-bit float render, our own dither and
/// Rec. 709 video-range conversion, hardware H.264 (via WebCodecs), a 1 s
/// primer from the loop's end that's encoded first and dropped, a keyframe
/// on frame 0 and every 2 s, and the average bitrate from ExportSettings.
export async function exportVideo(scene, { primerSeconds = 1, dither = 1, grain = 3, bitrateMode = "variable", quantizer = null, status = () => {} } = {}) {
  const { width: W, height: H, bitrate } = scene.export;
  const fps = scene.fps, N = scene.frameCount, P = Math.round(primerSeconds * fps);
  // quantizer: constant quality (a QP per frame, 0-51) instead of a bitrate target.
  const config = { codec: "avc1.64002A", width: W, height: H, framerate: fps,
    hardwareAcceleration: "prefer-hardware", latencyMode: "quality", avc: { format: "avc" },
    ...(quantizer != null ? { bitrateMode: "quantizer" } : { bitrate, bitrateMode }) };
  // Safari rejects bitrateMode "quantizer" with a TypeError rather than
  // reporting it unsupported.
  let support;
  try { support = await VideoEncoder.isConfigSupported(config); }
  catch (e) { support = { supported: false, reason: String(e) }; }
  if (!support.supported) return { supported: false, reason: support.reason, config, quantizer };

  const r = await renderer(scene, "rgba16float");
  const d = r.device;
  const module = d.createShaderModule({ code: await loadWGSL("output.wgsl") });
  const pipe = d.createComputePipeline({ layout: "auto", compute: { module, entryPoint: "to_nv12" } });
  const nvBytes = (W * H * 3) / 2;
  const nv = d.createBuffer({ size: nvBytes, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
  const uni = d.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
  const u = new DataView(new ArrayBuffer(32));
  u.setUint32(0, W, true); u.setUint32(4, H, true); u.setUint32(8, 0, true);   // static dither: frame 0's pattern
  u.setFloat32(12, dither, true); u.setFloat32(16, grain, true);
  d.queue.writeBuffer(uni, 0, u.buffer);
  const binds = new Map();
  const bindFor = (tex) => {
    if (!binds.has(tex)) binds.set(tex, d.createBindGroup({ layout: pipe.getBindGroupLayout(0), entries: [
      { binding: 0, resource: tex.createView() }, { binding: 1, resource: { buffer: nv } }, { binding: 2, resource: { buffer: uni } }] }));
    return binds.get(tex);
  };

  const chunks = [];
  let avcC = null, encodeError = null;
  const encoder = new VideoEncoder({
    output: (chunk, meta) => {
      if (meta?.decoderConfig?.description && !avcC) avcC = new Uint8Array(meta.decoderConfig.description);
      const data = new Uint8Array(chunk.byteLength);
      chunk.copyTo(data);
      chunks.push({ ts: chunk.timestamp, key: chunk.type === "key", data });
    },
    error: (e) => { encodeError = String(e); },
  });
  encoder.configure(config);

  const pool = [0, 1, 2, 3].map(() => d.createBuffer({ size: nvBytes, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ }));
  const inFlight = [];
  const total = P + N;
  const t0 = performance.now();
  let gpuWaitMs = 0;
  const colorSpace = { primaries: "bt709", transfer: "bt709", matrix: "bt709", fullRange: false };
  for (let s = 0; s < total; s++) {
    if (encodeError) break;
    const src = s < P ? N - P + s : s - P;        // primer: the loop's last second first
    const staging = pool[s % pool.length];
    if (inFlight.length >= pool.length) await finish(inFlight.shift());
    const enc = d.createCommandEncoder();
    const tex = r.encode(src / N, W, H, enc);
    const pass = enc.beginComputePass();
    pass.setPipeline(pipe);
    pass.setBindGroup(0, bindFor(tex));
    pass.dispatchWorkgroups(Math.ceil(W / 4 / 16), Math.ceil(H / 2 / 16));
    pass.end();
    enc.copyBufferToBuffer(nv, 0, staging, 0, nvBytes);
    d.queue.submit([enc.finish()]);
    inFlight.push({ s, staging, mapped: staging.mapAsync(GPUMapMode.READ) });
    if (s % 60 === 0) status(`export ${s}/${total}`);
  }
  while (inFlight.length) await finish(inFlight.shift());
  await encoder.flush();
  encoder.close();
  const seconds = (performance.now() - t0) / 1000;

  async function finish({ s, staging, mapped }) {
    const w0 = performance.now();
    await mapped;
    gpuWaitMs += performance.now() - w0;
    const frame = new VideoFrame(new Uint8Array(staging.getMappedRange()), { format: "NV12", codedWidth: W, codedHeight: H,
      timestamp: Math.round((s * 1e6) / fps), duration: Math.round(1e6 / fps), colorSpace });
    // Frame 0 is an IDR keyframe, then one every 2 s.
    const keyFrame = s === P || (s > P && (s - P) % (2 * fps) === 0);
    encoder.encode(frame, quantizer != null ? { keyFrame, avc: { quantizer } } : { keyFrame });
    frame.close();
    staging.unmap();
    while (encoder.encodeQueueSize > 8) await new Promise((res) => setTimeout(res, 1));
  }

  if (encodeError) return { supported: true, error: encodeError };
  // Drop the primer, then put frames on the movie timescale (600).
  const timescale = 600, frameDuration = timescale / fps;
  const kept = chunks.map((c) => ({ ...c, s: Math.round((c.ts * fps) / 1e6) })).filter((c) => c.s >= P);
  const samples = kept.map((c, i) => ({ data: c.data, key: c.key, pts: (c.s - P) * frameDuration, dts: i * frameDuration }));
  const reordered = samples.some((x) => x.pts !== x.dts);
  const file = mp4({ width: W, height: H, timescale, frameDuration, avcC, samples });
  return { supported: true, config: support.config ?? config, quantizer,
    frames: samples.length, expectedFrames: N, primerDropped: chunks.length - kept.length,
    firstKeptIsKey: samples[0]?.key, keyframes: samples.filter((x) => x.key).length, reordered,
    seconds: r3(seconds), fps: Math.round(total / seconds), gpuWaitSeconds: r3(gpuWaitMs / 1000),
    bytes: file.byteLength, bitrateMbps: r3((file.byteLength * 8) / (N / fps) / 1e6), targetMbps: bitrate / 1e6, file };
}

/// Each mipmap level of the scene's first image, posted as raw RGBA8, to
/// compare with Metal's generateMipmaps.
export async function mips(scene, post) {
  const r = await Renderer.create();
  const layer = scene.layers.find((l) => Object.values(l.values).some((v) => typeof v === "string"));
  const file = Object.values(layer.values).find((v) => typeof v === "string");
  const tex = await r.image(scene.id, file);
  const d = r.device, levels = [];
  for (let l = 0; l < tex.mipLevelCount; l++) {
    const w = Math.max(1, tex.width >> l), h = Math.max(1, tex.height >> l);
    const bpr = Math.ceil((w * 4) / 256) * 256;
    const buf = d.createBuffer({ size: bpr * h, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const enc = d.createCommandEncoder();
    enc.copyTextureToBuffer({ texture: tex, mipLevel: l }, { buffer: buf, bytesPerRow: bpr }, [w, h]);
    d.queue.submit([enc.finish()]);
    await buf.mapAsync(GPUMapMode.READ);
    const padded = new Uint8Array(buf.getMappedRange());
    const out = new Uint8Array(w * h * 4);
    for (let y = 0; y < h; y++) out.set(padded.subarray(y * bpr, y * bpr + w * 4), y * w * 4);
    await post(`mips/web-${l}.raw`, out);
    buf.destroy();
    levels.push([w, h]);
  }
  return { file, levels };
}
