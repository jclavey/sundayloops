// The loop solver (LoopCore/LoopSolver.swift): a loop length in whole frames,
// and whole cycles per loop for each layer with cyclic motion. It aims for the
// variety's target, keeps speeds within 5% where it can, and never goes past 60s.

import { motion, scaledMotion } from "./content";
import { varietyTarget, type Project, type Variety } from "./project";

export const tolerance = 0.05;
export const maxDurationLimit = 60;
/** The shortest loop (10 s since milestone 5; Swift allowed 1 s): shorter loops show their join too often, and flicker can catch the join at a still moment. */
export const minDuration = 10;

export interface Solution {
  frameCount: number;
  /** Whole cycles per loop, one per period given. */
  cycles: number[];
  /** Actual speed over preferred speed, one per period given. */
  speedRatios: number[];
}

const worstError = (s: Solution) => s.speedRatios.reduce((m, r) => Math.max(m, Math.abs(r - 1)), 0);

// Swift's .rounded() rounds halves away from zero; every value here is positive.
const round = (x: number) => Math.round(x);

export function evaluate(periods: number[], frameCount: number, fps: number): Solution {
  const d = frameCount / fps;
  const cycles: number[] = [], speedRatios: number[] = [];
  for (const t of periods) {
    const c = Math.max(1, round(d / t));
    cycles.push(c);
    speedRatios.push((c * t) / d);
  }
  return { frameCount, cycles, speedRatios };
}

/** `periods`: each cyclic layer's preferred cycle time in seconds.
 *  `longest`: the most the loop may be, if less than 60s. */
export function solve(periodsIn: number[], fps: number, variety: Variety = "balanced", lockedDuration?: number, longest?: number): Solution {
  const periods = periodsIn.map((p) => (Number.isFinite(p) && p > 0 ? p : maxDurationLimit));
  const minFrames = Math.max(1, Math.ceil(minDuration * fps));
  const hardMax = Math.trunc(maxDurationLimit * fps);
  const clampFrames = (seconds: number, top: number) => Math.min(Math.max(round(seconds * fps), minFrames), top);

  if (lockedDuration !== undefined) return evaluate(periods, clampFrames(lockedDuration, hardMax), fps);

  const target0 = varietyTarget[variety];
  const range = [target0 * 0.8, target0 * 1.2];
  const maxFrames = longest !== undefined ? clampFrames(longest, hardMax) : hardMax;
  const frames = (seconds: number) => clampFrames(seconds, maxFrames);
  let lo = frames(range[0]), hi = frames(range[1]);
  if (longest !== undefined && range[0] * fps > maxFrames) { lo = frames(longest * 0.8); hi = maxFrames; }
  const target = Math.min(frames(target0), hi);
  if (periods.length === 0) return evaluate(periods, target, fps);

  const fits = (s: Solution) => worstError(s) <= tolerance + 1e-9;
  const sameCycles = (a: Solution, b: Solution) => a.cycles.every((c, i) => c === b.cycles[i]);

  // The first lengths that fit all share the same cycle counts; of those,
  // take the one closest to the layers' own speeds.
  const firstFit = (from: number, to: number): Solution | undefined => {
    let best: Solution | undefined;
    for (let n = from; n <= to; n++) {
      const s = evaluate(periods, n, fps);
      if (best) {
        if (!fits(s) || !sameCycles(s, best)) return best;
        if (worstError(s) < worstError(best) - 1e-12) best = s;
      } else if (fits(s)) best = s;
    }
    return best;
  };
  const inRange = firstFit(lo, hi);
  if (inRange) return inRange;
  if (hi < maxFrames) { const s = firstFit(hi + 1, maxFrames); if (s) return s; }
  // Closest overall fit; ties go to the length nearest the target.
  let best = evaluate(periods, target, fps);
  for (let n = lo; n <= maxFrames; n++) {
    const s = evaluate(periods, n, fps);
    const e = worstError(s), be = worstError(best);
    if (e < be - 1e-12 || (Math.abs(e - be) <= 1e-12 && Math.abs(n - target) < Math.abs(best.frameCount - target))) best = s;
  }
  return best;
}

export interface LoopPlan {
  fps: number;
  frameCount: number;
  duration: number;
  /** Whole cycles per loop for each layer (by id) with cyclic motion. */
  cycles: Record<string, number>;
  /** Actual speed over preferred speed, for each layer with cyclic motion. */
  speedRatios: Record<string, number>;
}

/** Solves the loop at the export frame rate (or `fps`). Hidden layers count,
 *  so showing or hiding one doesn't change the length; speeds are as they
 *  render, with the motion intensity applied. */
export function loopPlan(p: Project, fps: number = p.export.fps): LoopPlan {
  const cyc: [string, number][] = [];
  for (const l of p.layers) {
    const m = motion(scaledMotion(l.content, p.loop.motionIntensity));
    if (m.kind === "cyclic") cyc.push([l.id, m.period]);
  }
  const s = solve(cyc.map((c) => c[1]), fps, p.loop.variety, p.loop.lockedDuration, p.loop.maxDuration);
  const cycles: Record<string, number> = {}, speedRatios: Record<string, number> = {};
  cyc.forEach(([id], i) => { cycles[id] = s.cycles[i]; speedRatios[id] = s.speedRatios[i]; });
  return { fps, frameCount: s.frameCount, duration: s.frameCount / fps, cycles, speedRatios };
}

/** A layer's speed change to fit the loop, as a signed fraction (0.07 for 7% faster). */
export const speedChange = (plan: LoopPlan, id: string) => (plan.speedRatios[id] ?? 1) - 1;
/** True when the layer's speed had to change by more than the tolerance. */
export const isAdjusted = (plan: LoopPlan, id: string) => Math.abs(speedChange(plan, id)) > tolerance + 1e-9;
/** The lengths a variety aims for. */
export const varietyRange = (v: Variety): [number, number] => [Math.max(varietyTarget[v] * 0.8, minDuration), varietyTarget[v] * 1.2];
/** The loop length menu's names for the varieties (their ids are kept in project files). */
export const varietyLabel = (v: Variety): string => `About ${varietyTarget[v]} s`;
