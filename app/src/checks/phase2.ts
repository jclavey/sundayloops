// Milestone S phase 2's checks, in the app's web view: the ports of Limits,
// ComfortCheck, LoopCheck and MotionMeasure against Swift's figures for each
// corpus scene (`looptool check-scenes` records them in scenes.json), and how
// long Randomise takes here.
//
//   checks:    per scene, each check's result beside Swift's, and whether
//              they agree within the bounds below. The renders differ from
//              Metal's by under half a code (images: a few), so figures
//              measured from them can differ a little; passes and fails must agree.
//   randomise: safe variations of presets, timed, with the comfort check's
//              own time and frame count, to judge whether it's quick enough.

import { comfortCheck, comfortPasses, type ComfortResult } from "./comfort";
import { Corpus, notComparable } from "./corpus";
import { loopCheck, loopCheckPasses, type LoopResult } from "./loopCheck";
import { isStill, isVerySlow, measureMotion, motionSummary, travels, type MotionResult } from "./motion";
import { safeVariations } from "./safeRandomiser";
import { problems } from "../core/limits";
import { loopPlan } from "../core/solver";
import { builtInPresets, projectFrom } from "../core/presets";
import type { Strength } from "../core/randomiser";
import { Renderer } from "../render/renderer";
import { httpAssets } from "../files/assets";

interface SwiftChecks {
  limits: { path: string; message: string }[];
  comfort: ComfortResult & { passes: boolean; problems: string[] };
  loop: LoopResult & { passes: boolean };
  motion: MotionResult & { summary: string };
}

const r4 = (x: number) => Math.round(x * 1e4) / 1e4;
const r6 = (x: number) => Math.round(x * 1e6) / 1e6;
const near = (a: number, b: number, abs: number, rel = 0) => Math.abs(a - b) <= abs + rel * Math.max(Math.abs(a), Math.abs(b));
const kind = (m: MotionResult) => (isStill(m) ? "still" : isVerySlow(m) ? "very slow" : travels(m) ? "travels" : "changes");

/** Bounds for agreeing with Swift. Brightness: a code is 1/255 of the
 *  display value, so a fraction of one changes mean luminance by well under
 *  0.002. Flash area: a cell is 1/1296 of the frame. */
export const bounds = { brightness: 0.002, flashCells: 2, step: { abs: 2e-6, rel: 0.05 }, motion: { abs: 0.002, rel: 0.1 } };

export async function runChecks(dir: string, filter: string[], say: (s: string) => void) {
  const corpus = Corpus.at(dir);
  const renderer = await Renderer.create("rgba32float");
  const results = [];
  const scenes = (await corpus.list(filter)) as Awaited<ReturnType<Corpus["list"]>>;
  for (const s of scenes) {
    const swift = (s as unknown as { checks?: SwiftChecks }).checks;
    const r: Record<string, unknown> = { scene: s.name };
    const skip = notComparable(s);
    if (skip) { results.push({ ...r, ok: true, skipped: skip } as Record<string, unknown>); say(`checks ${s.name}: skipped (${skip})`); continue; }
    try {
      if (!swift) throw new Error("no Swift checks in scenes.json: the parity corpus is older than phase 2: make it again from the tag swift-final");
      const p = await corpus.project(s.name);
      const plan = loopPlan(p);
      const assets = corpus.assets(s.name);
      const limits = problems(p).map(({ path, message }) => ({ path, message }));
      // Swift's limit of 8 layers above the background is gone (13 December 2026).
      const swiftLimits = swift.limits.filter((l) => !(l.path === "layers" && l.message.startsWith("at most 8 layers")));
      const limitsOK = JSON.stringify(limits) === JSON.stringify(swiftLimits.map(({ path, message }) => ({ path, message })));

      let t = performance.now();
      const c = await comfortCheck(renderer, p, plan, assets);
      const comfortMs = performance.now() - t;
      const cells = 48 * 27;
      const comfortOK = comfortPasses(c) === swift.comfort.passes && near(c.brightestMean, swift.comfort.brightestMean, bounds.brightness)
        && near(c.flashArea, swift.comfort.flashArea, bounds.flashCells / cells) && near(c.redFlashArea, swift.comfort.redFlashArea, bounds.flashCells / cells);

      t = performance.now();
      const l = await loopCheck(renderer, p, plan, assets);
      const loopMs = performance.now() - t;
      const loopOK = loopCheckPasses(l) === swift.loop.passes && near(l.typicalStep, swift.loop.typicalStep, bounds.step.abs, bounds.step.rel)
        && near(l.joinStep, swift.loop.joinStep, bounds.step.abs, bounds.step.rel);

      t = performance.now();
      const m = await measureMotion(renderer, p, plan, assets);
      const motionMs = performance.now() - t;
      const mb = bounds.motion;
      const motionOK = kind(m) === kind(swift.motion) && near(m.typical, swift.motion.typical, mb.abs, mb.rel)
        && near(m.fastest, swift.motion.fastest, mb.abs, mb.rel) && near(m.change, swift.motion.change, mb.abs / 10, mb.rel)
        && near(m.movingShare, swift.motion.movingShare, 0.05);

      Object.assign(r, {
        ok: limitsOK && comfortOK && loopOK && motionOK, limitsOK, comfortOK, loopOK, motionOK,
        frames: plan.frameCount, ms: { comfort: Math.round(comfortMs), loop: Math.round(loopMs), motion: Math.round(motionMs) },
        ...(limitsOK ? {} : { limits, swiftLimits: swift.limits }),
        comfort: { brightest: [r4(c.brightestMean), r4(swift.comfort.brightestMean)], frame: [c.brightestFrame, swift.comfort.brightestFrame],
          flash: [r4(c.flashArea), r4(swift.comfort.flashArea)], red: [r4(c.redFlashArea), r4(swift.comfort.redFlashArea)],
          passes: [comfortPasses(c), swift.comfort.passes] },
        loop: { seam: [r6(l.seamError), r6(swift.loop.seamError)], join: [r6(l.joinStep), r6(swift.loop.joinStep)],
          typical: [r6(l.typicalStep), r6(swift.loop.typicalStep)], twoFrame: [r4(l.twoFrameRatio), r4(swift.loop.twoFrameRatio)],
          passes: [loopCheckPasses(l), swift.loop.passes] },
        motion: { kind: [kind(m), kind(swift.motion)], typical: [r4(m.typical), r4(swift.motion.typical)], fastest: [r4(m.fastest), r4(swift.motion.fastest)],
          change: [r4(m.change), r4(swift.motion.change)], moving: [r4(m.movingShare), r4(swift.motion.movingShare)],
          ...(motionOK ? {} : { summary: motionSummary(m), swiftSummary: swift.motion.summary }) },
      });
    } catch (e) {
      Object.assign(r, { ok: false, error: String(e) });
    }
    results.push(r);
    say(`checks ${s.name}: ${r.ok ? "ok" : "FAIL"}${r.error ? ` ${r.error}` : ""}${r.ms ? ` (comfort ${(r.ms as { comfort: number }).comfort} ms for ${r.frames} frames)` : ""}`);
  }
  renderer.release();
  const failed = results.filter((r) => !r.ok).map((r) => r.scene as string);
  const skipped = results.filter((r) => r.skipped).map((r) => r.scene as string);
  return { test: "checks", scenes: results.length, failed, skipped, ok: failed.length === 0, bounds, results };
}

/** Times safe Randomise (6 variations, as the app's grid) on presets, at each strength. */
export async function runRandomise(say: (s: string) => void, presetIds: string[] = ["midnight-silk", "gentle-snow", "starry-night", "rising-embers"]) {
  const renderer = await Renderer.create("rgba32float");
  const assets = httpAssets("", []);
  const results = [];
  for (const id of presetIds) {
    const preset = builtInPresets.find((p) => p.id === id);
    if (!preset) continue;
    const project = projectFrom(preset);
    const plan = loopPlan(project);
    // One comfort check alone, warm.
    await comfortCheck(renderer, project, plan, assets);
    let t = performance.now();
    await comfortCheck(renderer, project, plan, assets);
    const oneCheckMs = performance.now() - t;
    for (const strength of ["subtle", "balanced", "bold"] as Strength[]) {
      const firsts: number[] = [];
      t = performance.now();
      const found = await safeVariations(project, { count: 6, strength, seed: 1, renderer, assets,
        onFound: () => firsts.push(Math.round(performance.now() - t)) });
      const ms = Math.round(performance.now() - t);
      results.push({ preset: id, strength, found: found.length, ms, firstMs: firsts[0] ?? null, eachMs: firsts,
        frames: plan.frameCount, oneCheckMs: Math.round(oneCheckMs), seeds: found.map((v) => v.seed) });
      say(`randomise ${id} ${strength}: ${found.length} in ${ms} ms (first after ${firsts[0]} ms; one check ${Math.round(oneCheckMs)} ms, ${plan.frameCount} frames)`);
    }
  }
  renderer.release();
  return { test: "randomise", results };
}
