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
// - Closer (feedback of 18 December 2026): the check renders at 192×108, where
//   a tiny particle is a fraction of a pixel and bloom works at 48×27, so a
//   star crossing those coarse pixels makes its steps jump about. With bloom,
//   25 to 53% of ordinary frames of fine stars or sparkles failed the step
//   ratios there, none at 960×540 (src/checks/joins.ts). So when the ratios
//   fail, the steps are measured again at 960×540 and judged there. The
//   figures at 192×108 are kept as they were (Swift's answers compare them).

import { cformat } from "../core/format";
import { layerMotion, motion } from "../core/content";
import type { MotionSpec } from "../core/declarations";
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
  /** The steps measured again at a finer size, after the ratios failed at the usual one: these are judged. */
  closer?: Steps & { width: number; height: number };
}

/** The steps around the join, as the continuity check judges them. */
export interface Steps { joinStep: number; typicalStep: number; twoFrameRatio: number }

/** The size the steps are measured at again when they fail at the usual one. */
export const closerSize: [number, number] = [960, 540];

export const seamTolerance = 1e-3;
const ratioRange = [0.75, 1.33];
const slowChangeThreshold = 2e-5;
const inRange = (x: number) => x >= ratioRange[0] && x <= ratioRange[1];

const ratioOf = (s: Steps) => (s.typicalStep > 0 ? s.joinStep / s.typicalStep : 1);
const stepsPass = (s: Steps) => inRange(ratioOf(s)) && inRange(s.twoFrameRatio);
/** The step across the join over the usual step, as judged (at the finer size, if measured there). */
export const stepRatio = (r: LoopResult) => ratioOf(r.closer ?? r);
/** One-frame steps too small to measure: continuity is judged by the join alone. */
export const isStill = (r: LoopResult) => r.typicalStep < 1e-6;
/** Nothing changes over the whole loop, not even slowly. */
export const isStillOverLoop = (r: LoopResult) => isStill(r) && r.loopChange < slowChangeThreshold;
export const loopPasses = (r: LoopResult) => r.seamError <= seamTolerance;
export const continuityPasses = (r: LoopResult) =>
  r.flicker === true || (isStill(r) ? r.joinStep < 1e-5 : stepsPass(r.closer ?? r));

/** A visible layer with flicker motion that moves (as it renders). */
export const flickers = (p: Project) => p.layers.some((l) => l.isVisible && l.opacity > 0
  && isFlicker(layerMotion(l.content)) && motion(renderContent(p, l)).kind !== "still");
const isFlicker = (m: MotionSpec) => m.style === "continuous" && m.flicker === true;
export const loopCheckPasses = (r: LoopResult) => loopPasses(r) && continuityPasses(r);

export function describeLoop(r: LoopResult): string {
  const e = (x: number) => x.toExponential(2).replace(/e([+-])(\d)$/, "e$10$2");
  const c = r.closer;
  return `seam error ${e(r.seamError)}, join step ${e(r.joinStep)}, typical ${e(r.typicalStep)}, ratio ${cformat("%.3f", ratioOf(r))}, `
    + `two-frame ratio ${cformat("%.3f", r.twoFrameRatio)}, change over the loop ${e(r.loopChange)}`
    + (c ? `; at ${c.width}×${c.height}: ratio ${cformat("%.3f", ratioOf(c))}, two-frame ratio ${cformat("%.3f", c.twoFrameRatio)}` : "")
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
  const steps = await stepsAtJoin(render, n, p0);
  const loopChange = Math.max(meanAbsDiff(p0, await render(0.25)), meanAbsDiff(p0, await render(0.5)));
  const result: LoopResult = { seamError: seam, ...steps, loopChange, ...(flickers(project) ? { flicker: true } : {}) };
  if (!continuityPasses(result) && !isStill(result) && width < closerSize[0]) {
    const [w, h] = closerSize;
    const fine = (phase: number) => renderer.readPixels(phase, w, h);
    result.closer = { ...(await stepsAtJoin(fine, n, await fine(0))), width: w, height: h };
  }
  return result;
}

/** The one- and two-frame steps across the join and around it, from frames -3 ... 2 (-1 is the last encoded frame). */
async function stepsAtJoin(render: (phase: number) => Promise<Float32Array>, n: number, p0: Float32Array): Promise<Steps> {
  const frames = new Map<number, Float32Array>();
  for (let i = -3; i <= 2; i++) frames.set(i, i === 0 ? p0 : await render((((i % n) + n) % n) / n));
  const diff = (a: number, b: number) => meanAbsDiff(frames.get(a)!, frames.get(b)!);
  const join = diff(-1, 0);
  const typical = median([diff(-3, -2), diff(-2, -1), diff(0, 1), diff(1, 2)]);
  const twoJoin = diff(-2, 0);
  // diff(-1, 1) also spans the join, so it's only one of three.
  const twoTypical = median([diff(-3, -1), diff(-1, 1), diff(0, 2)]);
  return { joinStep: join, typicalStep: typical, twoFrameRatio: twoTypical > 0 ? twoJoin / twoTypical : 1 };
}
