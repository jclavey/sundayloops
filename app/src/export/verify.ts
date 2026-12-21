// The checks after an export (as the Swift app's ExportVerifier): the file
// is read back as written, and its size, frame count, timing, keyframes,
// colour range and the join are checked; optionally each decoded frame is
// compared with a fresh render through the export pipeline (luma PSNR).
//
// The join: frame 0 follows the last frame when the clip loops. Its step
// (mean absolute luma change, in codes) must be in line with its neighbours'
// steps, or no bigger than the steps into the clip's other keyframes, since
// frame 0 is a keyframe and a keyframe always steps a little.

import { resolutionSize, bitrate, type Project } from "../core/project";
import { loopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import { readMp4 } from "./mp4read";
import { isFullRangeSPS } from "./sps";
import { Nv12Frames } from "./nv12";
import { Watchdog } from "./watchdog";
import { measureRate } from "./rate";
import { banding, idealLuma, type Banding } from "./banding";
import { Renderer } from "../render/renderer";
import { buildScene } from "../core/scene";

export interface ExportReport {
  width: number;
  height: number;
  expectedWidth: number;
  expectedHeight: number;
  frames: number;
  expectedFrames: number;
  decodedFrames: number;
  /** Every frame at i × the frame duration, in the file and out of the decoder. */
  timingOK: boolean;
  seconds: number;
  bytes: number;
  keyframes: number[];
  frameBytes: number[];
  mbps: number;
  peakMbps: number;
  targetMbps: number;
  /** Rec. 709 video range, in the colr box and the stream's own SPS. */
  colourOK: boolean;
  colourNote: string;
  /** Mean absolute luma change, in codes, from each frame to the next; the last wraps to frame 0. */
  steps: number[];
  /** Luma PSNR of each frame against a fresh render (only when asked for). */
  psnr: number[];
  /** Why decoding stopped, if it did. */
  decodeError: string;
  /** What the decoder gave: format and range (WebKit gives full range, converted back for the measures). */
  decodedAs: string;
  /** Banding in the file, and in the same frames before encoding (only when asked for). */
  banding: Banding[];
  bandingBefore: Banding[];
}

export interface Verdict {
  joinStep: number;
  typicalStep: number;
  joinRatio: number;
  keyframeStep: number | null;
  joinOK: boolean;
  sizeAndTimingOK: boolean;
  passed: boolean;
  /** What failed, in words for the person exporting. */
  problems: string[];
}

export function judge(r: ExportReport): Verdict {
  const s = r.steps, n = s.length;
  const joinStep = s[n - 1] ?? 0;
  let typicalStep = 0;
  if (n >= 6) {
    const around = [s[n - 4], s[n - 3], s[n - 2], s[0], s[1], s[2]].sort((a, b) => a - b);
    typicalStep = (around[2] + around[3]) / 2;
  }
  const joinRatio = typicalStep > 0 ? joinStep / typicalStep : 1;
  const intoKeys = r.keyframes.filter((k) => k > 0 && k - 1 < n).map((k) => s[k - 1]).sort((a, b) => a - b);
  const keyframeStep = intoKeys.length ? intoKeys[Math.floor(intoKeys.length / 2)] : null;
  let joinOK: boolean;
  if (typicalStep < 0.05 ? joinStep < 0.1 : joinRatio >= 0.7 && joinRatio <= 1.4) joinOK = true;
  else if (joinStep < typicalStep * 0.7) joinOK = false;      // a pause at the join
  else joinOK = joinStep <= (keyframeStep !== null ? keyframeStep * 1.3 : typicalStep + 0.5);

  const problems: string[] = [];
  if (r.width !== r.expectedWidth || r.height !== r.expectedHeight) problems.push(`It's ${r.width}×${r.height}, not ${r.expectedWidth}×${r.expectedHeight}.`);
  if (r.frames !== r.expectedFrames) problems.push(`It has ${r.frames} frames, not ${r.expectedFrames}.`);
  if (r.decodedFrames !== r.frames) problems.push(`Only ${r.decodedFrames} of its ${r.frames} frames could be decoded${r.decodeError ? ` (${r.decodeError})` : ""}.`);
  if (!r.timingOK) problems.push("Its frames aren't evenly timed.");
  if (r.keyframes[0] !== 0) problems.push("It doesn't start with a keyframe.");
  if (!r.colourOK) problems.push(`Its colour is labelled wrongly: ${r.colourNote}.`);
  // The measures are in summary(), under Details.
  if (!joinOK) problems.push(joinStep < typicalStep * 0.7 ? "It pauses for a moment at the loop point." : "It jumps at the loop point.");
  const sizeAndTimingOK = r.frames === r.expectedFrames && r.decodedFrames === r.frames && r.timingOK
    && r.width === r.expectedWidth && r.height === r.expectedHeight;
  return { joinStep, typicalStep, joinRatio, keyframeStep, joinOK, sizeAndTimingOK, passed: problems.length === 0, problems };
}

export function summary(r: ExportReport): string {
  const v = judge(r);
  const lines = [
    `Size: ${r.width}×${r.height}, ${(r.bytes / 1e6).toFixed(1)} MB, ${r.seconds.toFixed(2)}s, ${r.mbps.toFixed(1)} Mbps (busiest second ${r.peakMbps.toFixed(1)}, target ${r.targetMbps.toFixed(1)})`,
    `Frames: ${r.frames} of ${r.expectedFrames} expected, ${r.decodedFrames} decoded (${r.decodedAs}), timing ${r.timingOK ? "even" : "UNEVEN"}`,
    `Keyframes at: ${r.keyframes.slice(0, 12).join(", ")}${r.keyframes.length > 12 ? "…" : ""}`,
    `Colour: ${r.colourOK ? "Rec. 709, video range" : r.colourNote}`,
    `Join: step ${v.joinStep.toFixed(3)} vs neighbours ${v.typicalStep.toFixed(3)} (ratio ${v.joinRatio.toFixed(2)})`
      + (v.keyframeStep !== null ? `, vs other keyframes ${v.keyframeStep.toFixed(3)}` : "") + `: ${v.joinOK ? "ok" : "JUMP"}`,
  ];
  if (r.psnr.length) {
    const p = r.psnr, n = p.length, keys = new Set(r.keyframes);
    const mean = (a: number[]) => a.reduce((x, y) => x + y, 0) / Math.max(a.length, 1);
    lines.push(`Luma PSNR: mean ${mean(p).toFixed(2)} dB, min ${Math.min(...p).toFixed(2)}, max ${Math.max(...p).toFixed(2)}`);
    lines.push(`  keyframes mean ${mean(p.filter((_, i) => keys.has(i))).toFixed(2)} dB, other frames mean ${mean(p.filter((_, i) => !keys.has(i))).toFixed(2)} dB`);
    for (const [i, b] of r.banding.entries()) lines.push(`  banding at frame ${b.frame}: ${b.blurredRMS.toFixed(3)} codes RMS (before encoding ${r.bandingBefore[i].blurredRMS.toFixed(3)})`);
    lines.push(`  pulse at join (frame 0 minus last frame): ${p[0] - p[n - 1] >= 0 ? "+" : ""}${(p[0] - p[n - 1]).toFixed(2)} dB`);
  }
  return lines.join("\n");
}

/** Mean absolute difference, in codes. */
export function meanAbsDiff(a: Uint8Array, b: Uint8Array): number {
  const n = Math.min(a.length, b.length);
  let sum = 0;
  for (let i = 0; i < n; i++) { const d = a[i] - b[i]; sum += d < 0 ? -d : d; }
  return sum / n;
}

/** PSNR over the video range (219 codes of luma). */
export function psnr(a: Uint8Array, b: Uint8Array): number {
  const n = Math.min(a.length, b.length);
  let sum = 0;
  for (let i = 0; i < n; i++) { const d = a[i] - b[i]; sum += d * d; }
  return sum === 0 ? 99 : 10 * Math.log10((219 * 219) / (sum / n));
}

const fullToVideo = Uint8Array.from({ length: 256 }, (_, v) => Math.round(16 + (v * 219) / 255));

/** The luma plane of a decoded frame, `width` × `height`, rows packed. */
async function lumaOf(frame: VideoFrame, width: number, height: number): Promise<Uint8Array> {
  const rect = { x: 0, y: 0, width, height };
  const format = frame.format;
  if (format === "NV12" || format === "I420" || format === "I420A" || format === "I422" || format === "I444") {
    // Plane 0 is luma; ask for it laid out tightly, then take just those bytes.
    const size = frame.allocationSize({ rect });
    const buf = new Uint8Array(size);
    const layout = await frame.copyTo(buf, { rect });
    const y = layout[0], out = new Uint8Array(width * height);
    for (let row = 0; row < height; row++) out.set(buf.subarray(y.offset + row * y.stride, y.offset + row * y.stride + width), row * width);
    // WebKit's decoder gives full-range frames from a video-range stream (and says so): take them back to video range.
    if (frame.colorSpace.fullRange) for (let i = 0; i < out.length; i++) out[i] = fullToVideo[out[i]];
    return out;
  }
  throw new Error(`The decoder gave frames as ${format ?? "an unknown format"}, which the check can't read`);
}

export interface VerifyOptions {
  /** Compare each frame with a fresh render (slow: renders the whole loop again). */
  compare?: { assets: AssetSource; grain: number };
  /** Measure banding at these frames, after encoding and before (needs `compare`). */
  bandingFrames?: number[];
  onProgress?: (frame: number, total: number) => void;
  signal?: AbortSignal;
}

export async function verifyExport(file: Uint8Array, project: Project, opts: VerifyOptions = {}): Promise<ExportReport> {
  const plan = loopPlan(project);
  const fps = plan.fps;
  const [W, H] = resolutionSize[project.export.resolution];
  const track = readMp4(file);
  const frameDuration = track.timescale / fps;
  const n = track.samples.length;
  const presentation = track.samples.map((s) => s.pts).sort((a, b) => a - b);
  const timingOK = Number.isInteger(frameDuration) && presentation.every((t, i) => t === i * frameDuration)
    && track.samples.every((s, i) => s.dts === i * frameDuration);
  const keyframes = [...track.samples.entries()].filter(([, s]) => s.key)
    .map(([, s]) => presentation.indexOf(s.pts)).sort((a, b) => a - b);
  const frameBytes = [...track.samples].sort((a, b) => a.pts - b.pts).map((s) => s.data.byteLength);
  const rate = measureRate(frameBytes, fps);

  // Colour: the colr box and the SPS must both say video range, Rec. 709 (1, 1, 1).
  const notes: string[] = [];
  const c = track.colour;
  if (!c) notes.push("no colour box");
  else {
    if (c.primaries !== 1 || c.transfer !== 1 || c.matrix !== 1) notes.push(`colour box says ${c.primaries}/${c.transfer}/${c.matrix}, not Rec. 709`);
    if (c.fullRange) notes.push("colour box says full range");
  }
  const sps = track.avcC && (track.avcC[5] & 0x1f) > 0 ? track.avcC.subarray(8, 8 + ((track.avcC[6] << 8) | track.avcC[7])) : null;
  if (!sps) notes.push("no SPS");
  else if (isFullRangeSPS(sps)) notes.push("the stream's SPS says full range");

  const report: ExportReport = {
    width: track.width, height: track.height, expectedWidth: W, expectedHeight: H,
    frames: n, expectedFrames: plan.frameCount, decodedFrames: 0, timingOK,
    seconds: n / fps, bytes: file.byteLength, keyframes, frameBytes,
    mbps: rate.average / 1e6, peakMbps: rate.peak / 1e6, targetMbps: bitrate(project.export) / 1e6,
    colourOK: notes.length === 0, colourNote: notes.join(", "), steps: [], psnr: [], decodeError: "", decodedAs: "", banding: [], bandingBefore: [],
  };

  // Decode in order and compare each frame with the one before (and, if asked, with a fresh render).
  const reference = opts.compare ? await Nv12Frames.create(project, plan, opts.compare.assets, W, H, opts.compare.grain) : null;
  // The ideal frames come from a 32-bit float renderer, created only if banding is measured.
  const float: { r: Promise<Renderer> | null } = { r: null };
  const bandingRenderer = () => float.r ??= Renderer.create("rgba32float").then(async (r) => {
    await r.setScene(buildScene(project, plan), opts.compare!.assets);
    return r;
  });
  const waiting: VideoFrame[] = [];
  let decodeError: string | null = null;
  let wake: (() => void) | null = null;
  const decoder = new VideoDecoder({
    output: (f) => { waiting.push(f); wake?.(); },
    error: (e) => { decodeError = String(e); wake?.(); },
  });
  let first: Uint8Array | null = null, previous: Uint8Array | null = null, index = 0;
  const take = async () => {
    const f = waiting.shift()!;
    try {
      if (Math.round((f.timestamp * fps) / 1e6) !== index) report.timingOK = false;
      report.decodedAs ||= `${f.format}, ${f.colorSpace.fullRange ? "full" : "video"} range`;
      const luma = await lumaOf(f, track.width, track.height);
      if (previous) report.steps.push(meanAbsDiff(previous, luma));
      first ??= luma;
      if (reference) {
        const before = await reference.luma(index / plan.frameCount);
        report.psnr.push(psnr(luma, before));
        if (opts.bandingFrames?.includes(index)) {
          const ideal = idealLuma(await (await bandingRenderer()).readPixels(index / plan.frameCount, W, H));
          report.banding.push(banding(luma, ideal, W, H, index));
          report.bandingBefore.push(banding(before, ideal, W, H, index));
        }
      }
      previous = luma;
      index++;
      opts.onProgress?.(index, n);
    } finally { f.close(); }
  };
  // Reads frames as they come until `done`; gives up if the decoder sends nothing for a while,
  // or a frame's reading (its copy, the fresh render to compare) never finishes.
  const stallSeconds = 20;
  let lastOutput = performance.now();
  const reading = new Watchdog("Reading a frame of the check", stallSeconds, undefined, reference?.device);
  const drain = async (done: () => boolean) => {
    for (;;) {
      if (opts.signal?.aborted) throw new DOMException("Cancelled", "AbortError");
      if (waiting.length) { reading.alive(); await reading.wait(take()); lastOutput = performance.now(); continue; }
      if (done() || decodeError) return;
      if (performance.now() - lastOutput > stallSeconds * 1000) {
        decodeError = `the decoder stopped after ${index} frames (nothing for ${stallSeconds} s)`;
        return;
      }
      await new Promise<void>((res) => { wake = res; setTimeout(res, 5); });
    }
  };
  try {
    decoder.configure({ codec: track.codec, codedWidth: track.width, codedHeight: track.height,
      description: track.avcC ?? undefined, hardwareAcceleration: "no-preference" });
    for (const s of track.samples) {
      if (opts.signal?.aborted) throw new DOMException("Cancelled", "AbortError");
      if (decodeError) break;
      decoder.decode(new EncodedVideoChunk({ type: s.key ? "key" : "delta", timestamp: Math.round((s.pts * 1e6) / track.timescale),
        duration: Math.round(1e6 / fps), data: s.data }));
      // Frames are read and closed while waiting, never held: a hardware decoder has only a few to hand out
      // (Media Foundation stalled at the end of the first Windows run when they were held through the flush).
      await drain(() => decoder.decodeQueueSize <= 4);
    }
    if (!decodeError) {
      let flushed = false;
      decoder.flush().then(() => { flushed = true; wake?.(); }, (e) => { decodeError ??= String(e); flushed = true; wake?.(); });
      await drain(() => flushed && waiting.length === 0);
    }
  } catch (e) {
    if (e instanceof DOMException && e.name === "AbortError") throw e;
    decodeError ??= String(e);
  } finally {
    waiting.forEach((f) => f.close());
    if (decoder.state !== "closed") decoder.close();
    reference?.release();
    if (float.r) (await float.r).release();
  }
  if (previous && first) report.steps.push(meanAbsDiff(previous, first));
  report.decodedFrames = index;
  report.decodeError = decodeError ?? "";
  return report;
}
