// Randomise with the limits applied (LoopRender/SafeRandomiser.swift):
// variations that break a setting or speed limit the project didn't already
// break, or that are too bright for lyrics or flash, are thrown away and
// another seed is tried. A check the original already failed only rules a
// variation out if it's worse.

import { encodeProject } from "../core/file";
import { hash } from "../core/hash";
import { newProblems } from "../core/limits";
import type { Project } from "../core/project";
import { variation, type Scope, type Strength } from "../core/randomiser";
import { loopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import type { Renderer } from "../render/renderer";
import { brightnessPasses, comfortCheck, comfortPasses, maxFlashArea, type ComfortResult } from "./comfort";

export interface Variation {
  project: Project;
  /** Reproduces it: `variation(original, seed, strength, scope)`. */
  seed: number;
  comfort: ComfortResult;
}

/** Why a try wasn't kept: it broke a setting or speed limit, came out too
 *  bright for lyrics, or flashed. (Tries that change nothing aren't counted.) */
export type Rejection = "limits" | "bright" | "flash";

/** Up to `count` variations, from seeds derived from `seed`. Tries at most
 *  `count * 4` seeds; returns fewer if too many fail the checks. `onFound` is
 *  called as each is found (for a grid that fills in), `onRejected` as each
 *  try is turned down, and `keepGoing` is checked between tries. */
export async function safeVariations(project: Project, opts: {
  count: number; strength: Strength; scope?: Scope; seed: number; renderer: Renderer; assets: AssetSource;
  onFound?: (v: Variation) => void; onRejected?: (why: Rejection) => void; keepGoing?: () => boolean;
}): Promise<Variation[]> {
  const { count, strength, scope = "project", seed, renderer, assets } = opts;
  const found: Variation[] = [];
  const original = encodeProject(project);
  let before: ComfortResult | undefined;
  for (let attempt = 0; attempt < count * 4; attempt++) {
    if (found.length >= count || !(opts.keepGoing?.() ?? true)) break;
    const s = attempt === 0 ? seed : Math.max(1, hash(seed, attempt, 0x7e57));
    const candidate = variation(project, s, strength, scope);
    if (encodeProject(candidate) === original) continue;
    if (newProblems(project, candidate).length > 0) { opts.onRejected?.("limits"); continue; }
    const c = await comfortCheck(renderer, candidate, loopPlan(candidate), assets);
    if (!comfortPasses(c)) {
      before ??= await comfortCheck(renderer, project, loopPlan(project), assets);
      if (!acceptable(c, before)) { opts.onRejected?.(tooBright(c, before) ? "bright" : "flash"); continue; }
    }
    const v = { project: candidate, seed: s, comfort: c };
    found.push(v);
    opts.onFound?.(v);
  }
  return found;
}

/** Whether `c` fails the brightness check where `b` passed it, or is brighter than `b` was. */
function tooBright(c: ComfortResult, b: ComfortResult): boolean {
  return !brightnessPasses(c) && (brightnessPasses(b) || c.brightestMean > b.brightestMean + 0.005);
}

/** A failing check is only allowed if the original failed it too and this isn't worse. */
export function acceptable(c: ComfortResult, b: ComfortResult): boolean {
  const slack = 0.005;
  if (tooBright(c, b)) return false;
  if (c.flashArea > maxFlashArea && (b.flashArea <= maxFlashArea || c.flashArea > b.flashArea + slack)) return false;
  if (c.redFlashArea > maxFlashArea && (b.redFlashArea <= maxFlashArea || c.redFlashArea > b.redFlashArea + slack)) return false;
  return true;
}
