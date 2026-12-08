// Export to an MP4, as the Mac app's LoopExport does: the stack rendered in
// 16-bit float, our own dither and static grain, Rec. 709 video range (NV12),
// hardware H.264 through WebCodecs, a primer (the loop's last second, encoded
// first and dropped, so the encoder is warmed up at the join), a keyframe on
// frame 0 and every 2 s.
//
// Rate control, from part 1: Chromium (WebView2) takes a constant quantizer,
// QP 12 with grain 5, which matched or beat the Mac's banding. WebKit rejects
// "quantizer", so there the export uses the project's bitrate with the Mac's
// grain of 3.

import { buildScene } from "../core/scene";
import { bitrate, resolutionSize, type Project } from "../core/project";
import { loopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import { Renderer } from "../render/renderer";
import { loadWGSL } from "../render/wgsl";
import { mp4 } from "../checks/mp4.js";
import { isFullRangeSPS, videoRangeAvcC, videoRangeSample } from "./sps";

export interface ExportProgress { frame: number; total: number }

export interface ExportResult {
  file: Uint8Array;
  rateControl: string;
  frames: number;
  keyframes: number;
  seconds: number;
  fps: number;
  bytes: number;
  mbps: number;
  codec: string;
  /** The encoder marked its stream full range, and the export corrected it (WebKit does). */
  rangeCorrected: boolean;
}

export class ExportCancelled extends Error {}

const quantizer = 12;
const webkitBitrateYield = 0.72;

async function chooseConfig(width: number, height: number, fps: number, bps: number) {
  const base = { codec: "avc1.64002A", width, height, framerate: fps, hardwareAcceleration: "prefer-hardware" as const,
    latencyMode: "quality" as const, avc: { format: "avc" as const } };
  const qp: VideoEncoderConfig = { ...base, bitrateMode: "quantizer" as VideoEncoderBitrateMode };
  try {
    if ((await VideoEncoder.isConfigSupported(qp)).supported) return { config: qp, qp: true, grain: 5 };
  } catch { /* WebKit throws rather than saying no */ }
  // WebKit's encoder makes about 72% of the bitrate asked for (part 1: 18.1 Mbps for 25), so ask for more.
  const vbr: VideoEncoderConfig = { ...base, bitrate: Math.round(bps / webkitBitrateYield), bitrateMode: "variable" };
  const s = await VideoEncoder.isConfigSupported(vbr);
  if (!s.supported) throw new Error("This computer's video encoder can't make this H.264 file.");
  return { config: vbr, qp: false, grain: 3 };
}

export async function exportProject(p: Project, assets: AssetSource,
  { onProgress = (_: ExportProgress) => {}, signal }: { onProgress?: (p: ExportProgress) => void; signal?: AbortSignal } = {}): Promise<ExportResult> {
  const [W, H] = resolutionSize[p.export.resolution];
  const plan = loopPlan(p);
  const fps = plan.fps, N = plan.frameCount, P = Math.min(Math.round(fps), N);
  const { config, qp, grain } = await chooseConfig(W, H, fps, bitrate(p.export));

  // Its own renderer, so the preview's targets aren't resized under it.
  const r = await Renderer.create("rgba16float");
  await r.setScene(buildScene(p, plan), assets);
  const d = r.device;
  const module = d.createShaderModule({ code: await loadWGSL("output.wgsl") });
  const pipe = await d.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: "to_nv12" } });
  const nvBytes = (W * H * 3) / 2;
  const nv = d.createBuffer({ size: nvBytes, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
  const uni = d.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
  const u = new DataView(new ArrayBuffer(32));
  u.setUint32(0, W, true); u.setUint32(4, H, true); u.setUint32(8, 0, true);   // static dither: frame 0's pattern
  u.setFloat32(12, 1, true); u.setFloat32(16, grain, true);
  d.queue.writeBuffer(uni, 0, u.buffer);
  const binds = new Map<GPUTexture, GPUBindGroup>();
  const bindFor = (tex: GPUTexture) => {
    if (!binds.has(tex)) binds.set(tex, d.createBindGroup({ layout: pipe.getBindGroupLayout(0), entries: [
      { binding: 0, resource: tex.createView() }, { binding: 1, resource: { buffer: nv } }, { binding: 2, resource: { buffer: uni } }] }));
    return binds.get(tex)!;
  };

  const chunks: { ts: number; key: boolean; data: Uint8Array }[] = [];
  let avcC: Uint8Array | null = null;
  let encodeError: string | null = null;
  const encoder = new VideoEncoder({
    output: (chunk, meta) => {
      if (meta?.decoderConfig?.description && !avcC) avcC = new Uint8Array(meta.decoderConfig.description as ArrayBuffer);
      const data = new Uint8Array(chunk.byteLength);
      chunk.copyTo(data);
      chunks.push({ ts: chunk.timestamp, key: chunk.type === "key", data });
    },
    error: (e) => { encodeError = String(e); },
  });
  encoder.configure(config);

  const pool = [0, 1, 2, 3].map(() => d.createBuffer({ size: nvBytes, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ }));
  const inFlight: { s: number; staging: GPUBuffer; mapped: Promise<void> }[] = [];
  const total = P + N;
  const colorSpace: VideoColorSpaceInit = { primaries: "bt709", transfer: "bt709", matrix: "bt709", fullRange: false };
  const t0 = performance.now();

  const finish = async ({ s, staging, mapped }: { s: number; staging: GPUBuffer; mapped: Promise<void> }) => {
    await mapped;
    const frame = new VideoFrame(new Uint8Array(staging.getMappedRange()), { format: "NV12", codedWidth: W, codedHeight: H,
      timestamp: Math.round((s * 1e6) / fps), duration: Math.round(1e6 / fps), colorSpace });
    // Frame 0 is an IDR keyframe, then one every 2 s.
    const keyFrame = s === P || (s > P && (s - P) % (2 * fps) === 0);
    encoder.encode(frame, qp ? ({ keyFrame, avc: { quantizer } } as VideoEncoderEncodeOptions) : { keyFrame });
    frame.close();
    staging.unmap();
    while (encoder.encodeQueueSize > 8) await new Promise((res) => setTimeout(res, 1));
  };

  try {
    for (let s = 0; s < total; s++) {
      if (encodeError) break;
      if (signal?.aborted) throw new ExportCancelled();
      const src = s < P ? N - P + s : s - P;        // primer: the loop's last second first
      const staging = pool[s % pool.length];
      if (inFlight.length >= pool.length) await finish(inFlight.shift()!);
      const enc = d.createCommandEncoder();
      const tex = r.encode(src / N, W, H, enc)!;
      const pass = enc.beginComputePass();
      pass.setPipeline(pipe);
      pass.setBindGroup(0, bindFor(tex));
      pass.dispatchWorkgroups(Math.ceil(W / 4 / 16), Math.ceil(H / 2 / 16));
      pass.end();
      enc.copyBufferToBuffer(nv, 0, staging, 0, nvBytes);
      d.queue.submit([enc.finish()]);
      inFlight.push({ s, staging, mapped: staging.mapAsync(GPUMapMode.READ) });
      if (s % 10 === 0) onProgress({ frame: s, total });
    }
    while (inFlight.length) await finish(inFlight.shift()!);
    if (signal?.aborted) throw new ExportCancelled();
    await encoder.flush();
  } finally {
    if (encoder.state !== "closed") encoder.close();
    await d.queue.onSubmittedWorkDone();
    [...pool, nv, uni].forEach((b) => b.destroy());
    r.release();
  }
  if (encodeError) throw new Error(`The video encoder failed: ${encodeError}`);
  const seconds = (performance.now() - t0) / 1000;

  // Drop the primer, then put frames on the movie timescale (600).
  const timescale = 600, frameDuration = timescale / fps;
  const kept = chunks.map((c) => ({ ...c, s: Math.round((c.ts * fps) / 1e6) })).filter((c) => c.s >= P);
  // The pixels are video range; make the stream's own header say so (see sps.ts).
  const firstSPS = avcC ? spsOf(avcC) : null;
  const rangeCorrected = firstSPS !== null && isFullRangeSPS(firstSPS);
  if (avcC) avcC = videoRangeAvcC(avcC);
  const samples = kept.map((c, i) => ({ data: videoRangeSample(c.data), key: c.key, pts: (c.s - P) * frameDuration, dts: i * frameDuration }));
  if (samples.length !== N || !samples[0]?.key) throw new Error(`Export made ${samples.length} of ${N} frames`);
  const file = mp4({ width: W, height: H, timescale, frameDuration, avcC, samples });
  onProgress({ frame: total, total });
  return {
    file, rateControl: qp ? `QP ${quantizer}, grain ${grain}` : `${(bitrate(p.export) / 1e6).toFixed(1)} Mbps average, grain ${grain}`,
    frames: samples.length, keyframes: samples.filter((x) => x.key).length, seconds, fps: total / seconds,
    bytes: file.byteLength, mbps: (file.byteLength * 8) / (N / fps) / 1e6, codec: config.codec, rangeCorrected,
  };
}

function spsOf(avcC: Uint8Array): Uint8Array | null {
  if ((avcC[5] & 0x1f) === 0) return null;
  const len = (avcC[6] << 8) | avcC[7];
  return avcC.subarray(8, 8 + len);
}
