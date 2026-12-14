// Loop and continuity checks on rendered frames (LoopRender/LoopCheck.swift).
//
// - Loop: phase 1, rendered without wrapping, must match phase 0.
// - Continuity: the step from the last frame to frame 0 must be in line with
//   neighbouring steps, over one and two frames. This catches jumps in speed
//   and direction as well as position.
// - Flicker (milestone 5, decided 11 December 2026): a layer whose motion is
//   only brightness rising and falling (declared `flicker`, as Glow) has
//   turning points where its steps shrink to nothing and grow again, which
//   the step ratios read as a jump (about 30% of ordinary frames fail them).
//   While one is showing and moving, continuity isn't judged; the loop is,
//   by phase 1 matching phase 0.

import { cformat } from "../core/format";
import { motion } from "../core/content";
import { renderContent, type Project } from "../core/project";
import type { LoopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import type { Renderer } from "../render/renderer";
import { meanAbsDiff, showProject } from "./render";

export interface LoopResult {
  /** Largest per-channel difference between phase 1 and phase 0. */
  seamError: number;
  /** Mean absolute difference across the join (last frame to frame 0). */
  joinStep: number;
  /** Median of the neighbouring one-frame steps. */
  typicalStep: number;
  /** Two-frame step across the join, over its neighbours' median. */
  twoFrameRatio: number;
  /** Mean absolute difference from phase 0 to a quarter and half of the loop
   *  on (the larger): very slow movement whose one-frame steps are too small
   *  to measure still shows here. */
  loopChange: number;
  /** A flickering layer shows, so the step ratios aren't judged (absent in Swift's results). */
  flicker?: boolean;
}

export const seamTolerance = 1e-3;
const ratioRange = [0.75, 1.33];
const slowChangeThreshold = 2e-5;
const inRange = (x: number) => x >= ratioRange[0] && x <= ratioRange[1];

export const stepRatio = (r: LoopResult) => (r.typicalStep > 0 ? r.joinStep / r.typicalStep : 1);
/** One-frame steps too small to measure: continuity is judged by the join alone. */
export const isStill = (r: LoopResult) => r.typicalStep < 1e-6;
/** Nothing changes over the whole loop, not even slowly. */
export const isStillOverLoop = (r: LoopResult) => isStill(r) && r.loopChange < slowChangeThreshold;
export const loopPasses = (r: LoopResult) => r.seamError <= seamTolerance;
export const continuityPasses = (r: LoopResult) =>
  r.flicker === true || (isStill(r) ? r.joinStep < 1e-5 : inRange(stepRatio(r)) && inRange(r.twoFrameRatio));

/** A visible layer with flicker motion that moves (as it renders). */
export const flickers = (p: Project) => p.layers.some((l) => l.isVisible && l.opacity > 0
  && l.content.type.motion.style === "continuous" && l.content.type.motion.flicker === true && motion(renderContent(p, l)).kind !== "still");
export const loopCheckPasses = (r: LoopResult) => loopPasses(r) && continuityPasses(r);

export function describeLoop(r: LoopResult): string {
  const e = (x: number) => x.toExponential(2).replace(/e([+-])(\d)$/, "e$10$2");
  return `seam error ${e(r.seamError)}, join step ${e(r.joinStep)}, typical ${e(r.typicalStep)}, ratio ${cformat("%.3f", stepRatio(r))}, `
    + `two-frame ratio ${cformat("%.3f", r.twoFrameRatio)}, change over the loop ${e(r.loopChange)}`
    + `${isStillOverLoop(r) ? " (still)" : isStill(r) ? " (very slow)" : ""}${r.flicker ? " (flicker: steps not judged)" : ""}: ${loopCheckPasses(r) ? "pass" : "FAIL"}`;
}

const median = (v: number[]) => {
  const s = [...v].sort((a, b) => a - b);
  return s.length % 2 === 1 ? s[(s.length - 1) / 2] : (s[s.length / 2 - 1] + s[s.length / 2]) / 2;
};

export async function loopCheck(renderer: Renderer, project: Project, plan: LoopPlan, assets: AssetSource,
                                width = 192, height = 108): Promise<LoopResult> {
  await showProject(renderer, project, plan, assets);
  const n = plan.frameCount;
  const render = (phase: number) => renderer.readPixels(phase, width, height);
  const p0 = await render(0), p1 = await render(1);
  let seam = 0;
  for (let i = 0; i < p0.length; i += 4) {
    for (let c = 0; c < 3; c++) seam = Math.max(seam, Math.abs(p0[i + c] - p1[i + c]));
  }
  // Frames -3 ... 2 around the join (-1 is the last encoded frame).
  const frames = new Map<number, Float32Array>();
  for (let i = -3; i <= 2; i++) frames.set(i, i === 0 ? p0 : await render((((i % n) + n) % n) / n));
  const diff = (a: number, b: number) => meanAbsDiff(frames.get(a)!, frames.get(b)!);
  const join = diff(-1, 0);
  const typical = median([diff(-3, -2), diff(-2, -1), diff(0, 1), diff(1, 2)]);
  const twoJoin = diff(-2, 0);
  // diff(-1, 1) also spans the join, so it's only one of three.
  const twoTypical = median([diff(-3, -1), diff(-1, 1), diff(0, 2)]);
  const loopChange = Math.max(meanAbsDiff(p0, await render(0.25)), meanAbsDiff(p0, await render(0.5)));
  return { seamError: seam, joinStep: join, typicalStep: typical, twoFrameRatio: twoTypical > 0 ? twoJoin / twoTypical : 1, loopChange,
           ...(flickers(project) ? { flicker: true } : {}) };
}
