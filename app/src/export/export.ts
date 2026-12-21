// Export to an MP4, as the Mac app's LoopExport does: the stack rendered in
// 16-bit float, our own dither and static grain, Rec. 709 video range (NV12),
// hardware H.264 through WebCodecs, a primer (the loop's last second, encoded
// first and dropped, so the encoder is warmed up at the join), a keyframe on
// frame 0 and every 2 s.
//
// Rate control is per platform (rate.ts): a QP where the encoder takes one
// (WebView2), else a bitrate (WebKit). If the first pass comes out of line
// for size, it's encoded once more with corrected settings.

import { resolutionSize, type Project } from "../core/project";
import { loopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import { mp4 } from "../checks/mp4.js";
import { isFullRangeSPS, videoRangeAvcC, videoRangeSample } from "./sps";
import { Nv12Frames } from "./nv12";
import { describeRate, firstRateControl, judgeRate, measureRate, type RateControl } from "./rate";
import { settle, Watchdog } from "./watchdog";

export { ExportCancelled, ExportStalledError, GpuLostError } from "./watchdog";

export interface ExportProgress { frame: number; total: number; pass: number }

export interface ExportPass {
  rateControl: string;
  mbps: number;
  peakMbps: number;
  seconds: number;
  /** Why another pass followed, if one did. */
  note: string;
}

export interface ExportResult {
  file: Uint8Array;
  rateControl: string;
  /** The final pass's settings, so a check can render the same frames. */
  rate: RateControl;
  passes: ExportPass[];
  frames: number;
  keyframes: number;
  seconds: number;
  fps: number;
  bytes: number;
  mbps: number;
  peakMbps: number;
  codec: string;
  /** The encoder marked its stream full range, and the export corrected it (WebKit does). */
  rangeCorrected: boolean;
  /** Bitrate mode: what the encoder made of what it was asked for (WebKit's has been about 0.72). */
  bitrateYield: number | null;
}

/** The hardware encoder can't make this size and frame rate. */
export class EncoderUnsupportedError extends Error {
  constructor(readonly width: number, readonly height: number, readonly fps: number) {
    super(`VideoEncoder.isConfigSupported: no for H.264 ${width}×${height} at ${fps} fps`);
  }
}
/** The encoder stopped part way, or gave fewer frames than it was given. */
export class EncoderFailedError extends Error {}

/** How long an export waits with nothing moving (no frame back from the GPU, nothing from the encoder) before it gives up. */
export const stallSeconds = 30;
/** Setting up the frames compiles kernels and loads images, which can take a while the first time. */
const setupSeconds = 120;

const baseConfig = (width: number, height: number, fps: number) => ({ codec: "avc1.64002A", width, height, framerate: fps,
  hardwareAcceleration: "prefer-hardware" as const, latencyMode: "quality" as const, avc: { format: "avc" as const } });

/** Whether this encoder takes a constant quantizer (WebView2 does; WebKit throws rather than saying no). */
async function qpSupported(width: number, height: number, fps: number): Promise<boolean> {
  try {
    return !!(await VideoEncoder.isConfigSupported({ ...baseConfig(width, height, fps), bitrateMode: "quantizer" as VideoEncoderBitrateMode })).supported;
  } catch { return false; }
}

/** Whether this computer's encoder takes a QP for the project's export size (so whether exports use one). */
export function encoderTakesQP(p: Project): Promise<boolean> {
  const [W, H] = resolutionSize[p.export.resolution];
  return qpSupported(W, H, loopPlan(p).fps);
}

function configFor(rc: RateControl, width: number, height: number, fps: number): VideoEncoderConfig {
  return rc.kind === "qp" ? { ...baseConfig(width, height, fps), bitrateMode: "quantizer" as VideoEncoderBitrateMode }
    : { ...baseConfig(width, height, fps), bitrate: rc.ask, bitrateMode: "variable" };
}

interface Encoded { avcC: Uint8Array | null; chunks: { s: number; key: boolean; data: Uint8Array }[]; seconds: number }

/** One encode of the whole loop, primer first. Chunks are in decode order, numbered by source step. */
async function encodePass(frames: Nv12Frames, rc: RateControl, N: number, P: number, fps: number,
  onStep: (s: number) => void, signal?: AbortSignal): Promise<Encoded> {
  const { width: W, height: H, device: d, bytes } = frames;
  const config = configFor(rc, W, H, fps);
  if (!(await VideoEncoder.isConfigSupported(config)).supported) throw new EncoderUnsupportedError(W, H, fps);
  const chunks: Encoded["chunks"] = [];
  let avcC: Uint8Array | null = null;
  let encodeError: string | null = null;
  const dog = new Watchdog("The export", stallSeconds, signal, d);
  const encoder = new VideoEncoder({
    output: (chunk, meta) => {
      dog.alive();
      if (meta?.decoderConfig?.description && !avcC) avcC = new Uint8Array(meta.decoderConfig.description as ArrayBuffer);
      const data = new Uint8Array(chunk.byteLength);
      chunk.copyTo(data);
      chunks.push({ s: Math.round((chunk.timestamp * fps) / 1e6), key: chunk.type === "key", data });
    },
    error: (e) => { encodeError = String(e); },
  });
  encoder.configure(config);

  const pool = [0, 1, 2, 3].map(() => d.createBuffer({ size: bytes, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ }));
  const inFlight: { s: number; staging: GPUBuffer; mapped: Promise<void> }[] = [];
  const total = P + N;
  const colorSpace: VideoColorSpaceInit = { primaries: "bt709", transfer: "bt709", matrix: "bt709", fullRange: false };
  const t0 = performance.now();

  const finish = async ({ s, staging, mapped }: { s: number; staging: GPUBuffer; mapped: Promise<void> }) => {
    await dog.wait(mapped);
    dog.alive();
    const frame = new VideoFrame(new Uint8Array(staging.getMappedRange()), { format: "NV12", codedWidth: W, codedHeight: H,
      timestamp: Math.round((s * 1e6) / fps), duration: Math.round(1e6 / fps), colorSpace });
    // Frame 0 is an IDR keyframe, then one every 2 s.
    const keyFrame = s === P || (s > P && (s - P) % (2 * fps) === 0);
    encoder.encode(frame, rc.kind === "qp" ? ({ keyFrame, avc: { quantizer: rc.qp } } as VideoEncoderEncodeOptions) : { keyFrame });
    frame.close();
    staging.unmap();
    await dog.until(() => encoder.encodeQueueSize <= 8 || encodeError !== null);
  };

  try {
    for (let s = 0; s < total; s++) {
      if (encodeError) break;
      dog.check();
      const src = s < P ? N - P + s : s - P;        // primer: the loop's last second first
      const staging = pool[s % pool.length];
      if (inFlight.length >= pool.length) await finish(inFlight.shift()!);
      const enc = d.createCommandEncoder();
      frames.encode(src / N, enc);
      enc.copyBufferToBuffer(frames.nv, 0, staging, 0, bytes);
      d.queue.submit([enc.finish()]);
      inFlight.push({ s, staging, mapped: staging.mapAsync(GPUMapMode.READ) });
      if (s % 10 === 0) onStep(s);
    }
    while (inFlight.length) await finish(inFlight.shift()!);
    dog.check();
    if (!encodeError) await dog.wait(encoder.flush());
  } finally {
    if (encoder.state !== "closed") encoder.close();
    await settle(d.queue.onSubmittedWorkDone(), 2000);
    pool.forEach((b) => b.destroy());
  }
  if (encodeError) throw new EncoderFailedError(`The video encoder failed: ${encodeError}`);
  return { avcC, chunks, seconds: (performance.now() - t0) / 1000 };
}

export async function exportProject(p: Project, assets: AssetSource,
  { onProgress = (_: ExportProgress) => {}, signal, rate }: {
    onProgress?: (p: ExportProgress) => void; signal?: AbortSignal;
    /** Fixed rate control, with no second pass (for calibration). */
    rate?: RateControl;
  } = {}): Promise<ExportResult> {
  const [W, H] = resolutionSize[p.export.resolution];
  const plan = loopPlan(p);
  const fps = plan.fps, N = plan.frameCount, P = Math.min(Math.round(fps), N);
  let rc = rate ?? firstRateControl(p.export, await qpSupported(W, H, fps));

  // The grain is the same for every pass on a platform, so one set of frames serves them all.
  const frames = await new Watchdog("Setting up the export", setupSeconds, signal).wait(Nv12Frames.create(p, plan, assets, W, H, rc.grain));
  const passes: ExportPass[] = [];
  let kept: Encoded["chunks"] = [], avcC: Uint8Array | null = null, seconds = 0, measured = { average: 0, peak: 0 };
  try {
    for (let pass = 1; ; pass++) {
      const out = await encodePass(frames, rc, N, P, fps, (s) => onProgress({ frame: s, total: P + N, pass }), signal);
      seconds += out.seconds;
      // Drop the primer.
      kept = out.chunks.filter((c) => c.s >= P);
      avcC = out.avcC;
      if (kept.length !== N || !kept[0]?.key) throw new EncoderFailedError(`Export made ${kept.length} of ${N} frames`);
      measured = measureRate(kept.map((c) => c.data.byteLength), fps);
      const judged = rate ? { ok: true, retry: null, note: "" } : judgeRate(rc, measured, p.export);
      passes.push({ rateControl: describeRate(rc), mbps: measured.average / 1e6, peakMbps: measured.peak / 1e6, seconds: out.seconds, note: judged.note });
      if (judged.ok || !judged.retry || pass >= 2) break;
      rc = judged.retry;
    }
  } finally {
    await settle(frames.device.queue.onSubmittedWorkDone(), 2000);
    frames.release();
  }

  // The pixels are video range; make the stream's own header say so (see sps.ts). Then frames go on the movie timescale (600).
  const firstSPS = avcC ? spsOf(avcC) : null;
  const rangeCorrected = firstSPS !== null && isFullRangeSPS(firstSPS);
  if (avcC) avcC = videoRangeAvcC(avcC);
  const timescale = 600, frameDuration = timescale / fps;
  const samples = kept.map((c, i) => ({ data: videoRangeSample(c.data), key: c.key, pts: (c.s - P) * frameDuration, dts: i * frameDuration }));
  const file = mp4({ width: W, height: H, timescale, frameDuration, avcC, samples });
  onProgress({ frame: P + N, total: P + N, pass: passes.length });
  return {
    file, rateControl: describeRate(rc), rate: rc, passes,
    frames: samples.length, keyframes: samples.filter((x) => x.key).length, seconds, fps: (passes.length * (P + N)) / seconds,
    bytes: file.byteLength, mbps: measured.average / 1e6, peakMbps: measured.peak / 1e6, codec: "avc1.64002A", rangeCorrected,
    bitrateYield: rc.kind === "bitrate" ? measured.average / rc.ask : null,
  };
}

function spsOf(avcC: Uint8Array): Uint8Array | null {
  if ((avcC[5] & 0x1f) === 0) return null;
  const len = (avcC[6] << 8) | avcC[7];
  return avcC.subarray(8, 8 + len);
}
