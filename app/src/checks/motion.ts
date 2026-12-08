// How fast things move in a project or a layer, measured from rendered frames
// (LoopRender/MotionMeasure.swift), for the assistant, which only sees stills.
// Works the same for every layer type, without knowing what its settings mean.
//
// Frames are rendered small (256×144, grey) at a few points in the loop.
// Textured blocks are matched against the next frame and a few frames on
// (whichever measures the movement better) to find how far they moved.
// Blocks with no clear match (fading, morphing) count as changing rather than
// moving; the picture's change per frame measures those.

import { cformat } from "../core/format";
import type { Project } from "../core/project";
import type { LoopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import type { Renderer } from "../render/renderer";
import { showProject } from "./render";

export interface MotionResult {
  /** Speed of the typical moving part (median), in frame heights per second. */
  typical: number;
  /** Speed of the fastest parts (95th percentile), in frame heights per second. */
  fastest: number;
  /** The largest movement from one frame to the next (the fastest parts), in frame heights. */
  largestStep: number;
  /** Mean direction of the moving parts (x right, y down), if they mostly agree. */
  direction: [number, number] | null;
  /** Share of the textured parts that move measurably. */
  movingShare: number;
  /** Share of the textured parts that could be followed at all (not fading or morphing). */
  trackedShare: number;
  /** Mean change in the picture over `changeSeconds`, 0–1 of full brightness (display-encoded). */
  change: number;
  /** The most it changes over `changeSeconds`, at the points measured. */
  largestChange: number;
  /** The time the change is measured over (half a second, or less for very short loops). */
  changeSeconds: number;
  /** The export frame rate the per-frame figures are for. */
  fps: number;
  /** Share of the picture that changes visibly (by more than 2 of 255) over
   *  `slowSeconds`, a quarter of the loop, at the points measured. */
  slowShare: number;
  slowSeconds: number;
}

/** Nothing moves or changes visibly, not even slowly. */
export const isStill = (r: MotionResult) => r.movingShare < 0.02 && r.largestChange < 0.002 && r.slowShare < 0.001;
/** Changes, but too slowly for the half-second measurements to see. */
export const isVerySlow = (r: MotionResult) => !isStill(r) && r.movingShare < 0.02 && r.largestChange < 0.002;
/** Movement was measured (rather than only change). */
export const travels = (r: MotionResult) => r.movingShare >= 0.1 && r.typical > 0;

/** Where the moving parts go, in words. */
export function directionText(r: MotionResult): string {
  if (!travels(r)) return "";
  if (!r.direction) return "in several directions";
  const a = (Math.atan2(-r.direction[1], r.direction[0]) * 180) / Math.PI; // counter-clockwise from right, y up
  const names = ["right", "up and right", "up", "up and left", "left", "down and left", "down", "down and right"];
  return names[Math.trunc(((a + 360 + 22.5) % 360) / 45) % 8];
}

/** One line for the assistant (Swift's words). */
export function motionSummary(r: MotionResult): string {
  if (isStill(r)) return "still: nothing moves or changes";
  if (isVerySlow(r)) {
    return `moves or changes very slowly: too little in ${cformat("%.2g", r.changeSeconds)}s to measure, but over ${cformat("%.3g", r.slowSeconds)}s (a quarter of the loop) about ${cformat("%.1f", r.slowShare * 100)}% of the picture changes visibly`;
  }
  const parts: string[] = [];
  if (travels(r)) {
    parts.push(`moves ${directionText(r)}: typically ${cformat("%.3f", r.typical)} frame heights/s, fastest parts ${cformat("%.3f", r.fastest)}/s; largest step between frames ${cformat("%.4f", r.largestStep)} frame heights (${cformat("%.1f", r.largestStep * 1080)} px at 1080p)`);
    if (r.movingShare < 0.5) parts.push(`about ${cformat("%.0f", r.movingShare * 100)}% of what's visible moves`);
  } else {
    parts.push("no measurable travel");
  }
  if (r.trackedShare < 0.6 && !isStill(r)) parts.push("much of it changes shape, fades or twinkles rather than travelling");
  parts.push(`over ${cformat("%.2g", r.changeSeconds)}s the picture changes by ${cformat("%.1f", r.change * 100)}% of full brightness on average (${cformat("%.1f", r.largestChange * 100)}% at most)`);
  return parts.join("; ");
}

const width = 256, height = 144, block = 16, radius = 8;
type V = [number, number];
const len = (v: V) => Math.hypot(v[0], v[1]);
/** Swift's .rounded(): halves away from zero. */
const rounded = (x: number) => Math.sign(x) * Math.round(Math.abs(x));

/** Measures `project` (usually one layer alone) at `samples` points in the loop.
 *
 *  Each textured block is followed over 1 frame, then about 0.1s, then 0.5s,
 *  each search centred where the shorter one predicts: the longer steps make
 *  slow movement precise, and a match that disagrees with the prediction
 *  (another, similar dot) stops the chain. */
export async function measureMotion(renderer: Renderer, project: Project, plan: LoopPlan, assets: AssetSource, samples = 4): Promise<MotionResult> {
  await showProject(renderer, project, plan, assets);
  const n = plan.frameCount, fps = plan.fps;
  const grey = async (phase: number) => {
    const px = await renderer.readPixels(phase % 1, width, height);
    const out = new Float32Array(width * height);
    for (let i = 0; i < out.length; i++) out[i] = Math.fround(0.2126 * px[i * 4] + 0.7152 * px[i * 4 + 1] + 0.0722 * px[i * 4 + 2]);
    return out;
  };
  const s1 = Math.max(2, rounded(0.1 * fps));
  const steps = [s1, Math.max(s1 + 1, rounded(0.5 * fps))].filter((s) => s * 2 <= n);
  const changeStep = steps.at(-1) ?? 1;
  const speeds: number[] = [], vectors: V[] = [], changes: number[] = [], slowShares: number[] = [];
  let textured = 0, tracked = 0;
  for (let k = 0; k < samples; k++) {
    const start = (k + 0.37) / samples;
    const a = await grey(start);
    const next = await grey(start + 1 / n);
    const later: { step: number; frame: Float32Array }[] = [];
    for (const step of steps) later.push({ step, frame: await grey(start + step / n) });
    const far = later.at(-1)?.frame ?? next;
    let sum = 0;
    for (let i = 0; i < a.length; i++) sum += Math.abs(a[i] - far[i]);
    changes.push(sum / a.length);
    const quarter = await grey(start + 0.25);
    let visible = 0;
    for (let i = 0; i < a.length; i++) if (Math.abs(a[i] - quarter[i]) > 2 / 255) visible++;
    slowShares.push(visible / a.length);
    for (let y = radius; y + block + radius <= height; y += 16) {
      for (let x = radius; x + block + radius <= width; x += 20) {
        if (!(texture(a, x, y) > 0.004)) continue;
        textured++;
        let v = match(a, next, x, y, [0, 0]);
        if (!v) continue;
        // A one-frame match must be confirmed 0.1s on: one that jumped to a neighbouring dot isn't.
        let confirmed = later.length === 0;
        for (const { step, frame } of later) {
          const predicted: V = [v[0] * step, v[1] * step];
          const d = match(a, frame, x, y, [rounded(predicted[0]), rounded(predicted[1])]);
          if (!d || len([d[0] - predicted[0], d[1] - predicted[1]]) > 1.5 + 0.1 * len(predicted)) break;
          v = [d[0] / step, d[1] / step];
          confirmed = true;
        }
        if (!confirmed) continue;
        tracked++;
        speeds.push(len(v));
        if (len(v) > 0.02) vectors.push(v);
      }
    }
  }
  const moving = speeds.filter((s) => s > 0.02).sort((p, q) => p - q);
  const pct = (p: number) => (moving.length === 0 ? 0 : moving[Math.min(moving.length - 1, Math.trunc((moving.length - 1) * p))]);
  const perSecond = fps / height;
  let direction: V | null = null;
  if (vectors.length) {
    const mean = vectors.reduce<V>((m, v) => { const l = Math.max(len(v), 1e-9); return [m[0] + v[0] / l, m[1] + v[1] / l]; }, [0, 0]);
    mean[0] /= vectors.length; mean[1] /= vectors.length;
    if (len(mean) > 0.6) direction = [mean[0] / len(mean), mean[1] / len(mean)];
  }
  return {
    typical: pct(0.5) * perSecond, fastest: pct(0.95) * perSecond, largestStep: pct(0.95) / height, direction,
    movingShare: textured === 0 ? 0 : moving.length / textured,
    trackedShare: textured === 0 ? 1 : tracked / textured,
    change: changes.reduce((s, c) => s + c, 0) / Math.max(changes.length, 1),
    largestChange: changes.length ? Math.max(...changes) : 0, changeSeconds: changeStep / fps, fps,
    slowShare: slowShares.length ? Math.max(...slowShares) : 0, slowSeconds: plan.duration / 4,
  };
}

/** Standard deviation of a block's brightness. */
function texture(a: Float32Array, x: number, y: number): number {
  let s = 0, s2 = 0;
  for (let j = 0; j < block; j++) for (let i = 0; i < block; i++) { const v = a[(y + j) * width + x + i]; s += v; s2 += v * v; }
  const n = block * block;
  return Math.sqrt(Math.max(0, s2 / n - (s / n) * (s / n)));
}

/** Where the block at (x, y) in `a` went in `b`, searching `radius` pixels
 *  around the shift `c`, to a tenth of a pixel or so; null if there's no
 *  clear match or the search would leave the frame. */
function match(a: Float32Array, b: Float32Array, x: number, y: number, c: V): V | null {
  if (!(x + c[0] - radius >= 0 && x + c[0] + radius + block <= width && y + c[1] - radius >= 0 && y + c[1] + radius + block <= height)) return null;
  const side = 2 * radius + 1;
  const sad = new Float32Array(side * side);
  for (let dy = -radius; dy <= radius; dy++) {
    for (let dx = -radius; dx <= radius; dx++) {
      let total = 0;
      for (let j = 0; j < block; j++) {
        const ra = (y + j) * width + x, rb = (y + c[1] + dy + j) * width + x + c[0] + dx;
        for (let i = 0; i < block; i++) total += Math.abs(a[ra + i] - b[rb + i]);
      }
      sad[(dy + radius) * side + dx + radius] = total;
    }
  }
  let best = 0;
  for (let i = 0; i < sad.length; i++) if (sad[i] < sad[best]) best = i;
  const bx = best % side, by = Math.trunc(best / side);
  const n = block * block;
  // The match must be close, and clearly better than the other shifts.
  const median = [...sad].sort((p, q) => p - q)[Math.trunc(sad.length / 2)];
  if (!(sad[best] / n < 0.03 && sad[best] < 0.5 * median)) return null;
  const refine = (lo: number, mid: number, hi: number) => { const d = lo - 2 * mid + hi; return d > 0 ? Math.max(-0.5, Math.min(0.5, (lo - hi) / (2 * d))) : 0; };
  let fx = c[0] + bx - radius, fy = c[1] + by - radius;
  if (bx > 0 && bx < side - 1) fx += refine(sad[best - 1], sad[best], sad[best + 1]);
  if (by > 0 && by < side - 1) fy += refine(sad[best - side], sad[best], sad[best + side]);
  return [fx, fy];
}
