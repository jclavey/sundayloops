// Milestone S phase 1's renderer checks, on the parity corpus in
// checks/scenes (not in git): each scene is a project as Swift saved it, with
// Metal's frames of it. The Swift app is retired, so the corpus is frozen; it
// was made by `looptool check-scenes` (scripts/make-check-scenes.sh at the tag
// swift-final, which can make it again from that checkout). Here the app's own core reads
// the project and builds the scene, and the app's renderer draws it, so the
// whole path is checked, not a copy of it.
//
//   match: WebGPU against Metal at each reference phase, in 8-bit codes. A
//          scene passes if no pixel is off by half a code or more, or, for
//          scenes with images, within IMAGE_BOUND (see there).
//   loops: phase 1 must equal phase 0 exactly, and the step across the loop
//          point must look like any other step (as LoopRenderTests does).
//
// The corpus is read from disk through the app (scenes=<folder> in
// SUNDAYLOOPS_ARGS), or over HTTP from /scenes in a plain browser.

import { decodeProject } from "../core/file";
import { buildScene } from "../core/scene";
import { loopPlan, minDuration } from "../core/solver";
import { flickers } from "./loopCheck";
import { Renderer } from "../render/renderer";
import { httpAssets, tauri, type AssetSource } from "../files/assets";

export interface CorpusScene { name: string; phases: number[]; width: number; height: number; duration: number; fps: number; frameCount: number }

export class Corpus {
  private constructor(private readonly dir: string) {}

  /** The corpus in `dir` (a folder on disk in the app, else /scenes over HTTP). */
  static at(dir: string) { return new Corpus(dir); }

  async bytes(path: string): Promise<ArrayBuffer> {
    if (tauri() && this.dir) {
      const { invoke } = await import("@tauri-apps/api/core");
      // Joined with the folder's own separator (a Windows path has backslashes).
      const sep = this.dir.includes("\\") ? "\\" : "/";
      return invoke<ArrayBuffer>("read_file", { path: this.dir + sep + path.replaceAll("/", sep) });
    }
    const r = await fetch(`scenes/${path}`);
    if (!r.ok) throw new Error(`scenes/${path}: ${r.status}`);
    return r.arrayBuffer();
  }

  async list(filter: string[]): Promise<CorpusScene[]> {
    const all = (JSON.parse(new TextDecoder().decode(await this.bytes("scenes.json"))) as { scenes: CorpusScene[] }).scenes;
    return filter.length ? all.filter((s) => filter.some((f) => s.name.includes(f))) : all;
  }

  assets(name: string): AssetSource {
    if (!tauri() || !this.dir) return httpAssets(`scenes/${name}/assets`, []);
    const corpus = this;
    return { key: `${this.dir}/${name}/assets`, async load(file) {
      try { return new Blob([await corpus.bytes(`${name}/assets/${file}`)]); } catch { return null; }
    }, async list() { return []; } };
  }

  async project(name: string) {
    return decodeProject(new TextDecoder().decode(await this.bytes(`${name}/project.json`)));
  }
}

const r3 = (x: number) => Math.round(x * 1000) / 1000;

/** Prepares `renderer` for a corpus scene; returns its frame count. */
async function load(renderer: Renderer, corpus: Corpus, s: CorpusScene) {
  const p = await corpus.project(s.name);
  const plan = loopPlan(p);
  const scene = buildScene(p, plan);
  await renderer.setScene(scene, corpus.assets(s.name));
  const problems = Object.entries(renderer.problems);
  renderer.problems = {};
  const usesImages = scene.layers.some((l) => Object.values(l.values).some((v) => typeof v === "string"));
  return { plan, problems, usesImages };
}

/** Saves a check's picture (the app's results folder), if pictures were asked for. */
export type SavePicture = ((name: string, png: Blob) => Promise<void>) | null;

/** RGB in 0..1 (stride 3 or 4) as a PNG. */
async function png(w: number, h: number, value: (i: number, c: number) => number): Promise<Blob> {
  const canvas = new OffscreenCanvas(w, h);
  const ctx = canvas.getContext("2d")!;
  const img = ctx.createImageData(w, h);
  for (let i = 0; i < w * h; i++) {
    for (let c = 0; c < 3; c++) img.data[i * 4 + c] = Math.round(Math.min(Math.max(value(i, c), 0), 1) * 255);
    img.data[i * 4 + 3] = 255;
  }
  ctx.putImageData(img, 0, 0);
  return canvas.convertToBlob({ type: "image/png" });
}

/**
 * Layers drawn from images are held to a looser bound (decided 8 December
 * 2026, milestone S phase 1). Metal's references come from the AMD 5300M,
 * whose driver blends mip levels "brilinear"; other GPUs (both Windows ones,
 * probably Apple Silicon) blend linearly, and the hardware's blend is kept
 * rather than written out in the shaders. Forcing a linear blend on the Mac
 * reproduces Windows' figures scene by scene, so this is the reference GPU,
 * not the port. Measured worst on the Windows GPUs and the Mac: 12.7 codes at
 * a few sprite pixels, 3.6 at the 99.9th percentile, a mean of 0.03.
 * Everything else must be within half a code.
 */
export const IMAGE_BOUND = { max: 16, p999: 4, mean: 0.1 };

/** Why a scene can't be compared with the frames and figures recorded for it, if it can't:
 *  Swift's corpus has loops under the 10 s minimum (since milestone 5), which now plan as 10 s. */
export const notComparable = (s: CorpusScene) =>
  s.duration < minDuration - 1e-9 ? `its ${s.duration}s loop is under the ${minDuration}s minimum, so it plans differently now` : undefined;

/** WebGPU against Metal for one scene. With `picture`, failing frames are saved: WebGPU's, Metal's and the difference (×16). */
export async function match(renderer: Renderer, corpus: Corpus, s: CorpusScene, picture: SavePicture = null) {
  const skip = notComparable(s);
  if (skip) return { scene: s.name, ok: true, skipped: skip };
  const { plan, problems, usesImages } = await load(renderer, corpus, s);
  const frames = [];
  for (const phase of s.phases) {
    const ref = new Uint16Array(await corpus.bytes(`${s.name}/ref-${phase.toFixed(4)}.rgb16`));
    const web = await renderer.readPixels(phase, s.width, s.height);
    let max = 0, sum = 0, overHalf = 0, worst = -1;
    const pixels = s.width * s.height;
    const each = new Float32Array(pixels);
    for (let i = 0; i < pixels; i++) {
      let m = 0;
      for (let c = 0; c < 3; c++) {
        const w = Math.min(Math.max(web[i * 4 + c], 0), 1);
        m = Math.max(m, Math.abs(w - ref[i * 3 + c] / 65535));
      }
      sum += m;
      each[i] = m;
      if (m > max) { max = m; worst = i; }
      if (m * 255 >= 0.5) overHalf++;
    }
    each.sort();
    const f: Record<string, unknown> = { phase, maxCodes: r3(max * 255), meanCodes: r3((sum / pixels) * 255),
      p999Codes: r3(each[Math.floor(pixels * 0.999)] * 255), pixelsOverHalfCode: overHalf };
    if (worst >= 0) {
      f.worst = { x: worst % s.width, y: Math.floor(worst / s.width),
        web: [0, 1, 2].map((c) => r3(web[worst * 4 + c] * 255)), metal: [0, 1, 2].map((c) => r3((ref[worst * 3 + c] / 65535) * 255)) };
    }
    frames.push(f);
    if (picture && max * 255 >= 0.5) {
      const tag = `${s.name}-${phase.toFixed(2)}`;
      await picture(`${tag}-webgpu.png`, await png(s.width, s.height, (i, c) => web[i * 4 + c]));
      await picture(`${tag}-metal.png`, await png(s.width, s.height, (i, c) => ref[i * 3 + c] / 65535));
      await picture(`${tag}-diff16.png`, await png(s.width, s.height, (i, c) => 16 * Math.abs(Math.min(Math.max(web[i * 4 + c], 0), 1) - ref[i * 3 + c] / 65535)));
    }
  }
  const maxCodes = Math.max(...frames.map((f) => f.maxCodes as number));
  // The plan must be Swift's too, or the frames compared aren't the same moment.
  const samePlan = Math.abs(plan.duration - s.duration) < 1e-9 && plan.frameCount === s.frameCount;
  const strict = maxCodes < 0.5;
  const close = frames.every((f) => (f.maxCodes as number) < IMAGE_BOUND.max && (f.p999Codes as number) < IMAGE_BOUND.p999
    && (f.meanCodes as number) < IMAGE_BOUND.mean);
  const pass = strict || (usesImages && close);
  return { scene: s.name, ok: pass && problems.length === 0 && samePlan, strict, bound: usesImages ? "images" : "strict",
           maxCodes, samePlan, settingsProblems: problems, frames };
}

/** Phase 1 equals phase 0, and the join is an ordinary step. */
export async function loops(renderer: Renderer, corpus: Corpus, s: CorpusScene, width = 480, height = 270) {
  const { plan } = await load(renderer, corpus, s);
  const n = plan.frameCount;
  const px = (phase: number) => renderer.readPixels(phase, width, height);
  const meanCodes = (a: Float32Array, b: Float32Array) => {
    let sum = 0, max = 0;
    for (let i = 0; i < a.length; i += 4) {
      let m = 0;
      for (let c = 0; c < 3; c++) m = Math.max(m, Math.abs(a[i + c] - b[i + c]));
      sum += m; max = Math.max(max, m);
    }
    return { mean: (sum / (a.length / 4)) * 255, max: max * 255 };
  };
  const p0 = await px(0);
  const ends = meanCodes(await px(1), p0);
  const join = meanCodes(p0, await px((n - 1) / n)).mean;
  const steps = [];
  for (const f of [1, Math.floor(n / 3), Math.floor((2 * n) / 3)]) steps.push(meanCodes(await px(f / n), await px((f - 1) / n)).mean);
  const largest = Math.max(...steps);
  // As expectLoops: the join no bigger than twice the largest other step (with a floor for still layers).
  // A flickering layer's steps turn through nothing (see loopCheck.ts), so only phase 1 = phase 0 counts then.
  const flicker = flickers(await corpus.project(s.name));
  const joinOK = flicker || join <= 2 * largest + 1e-3;
  return { scene: s.name, ok: ends.max === 0 && joinOK, phase1EqualsPhase0: ends.max === 0, phase1VsPhase0MaxCodes: r3(ends.max),
           joinStepMeanCodes: r3(join), otherStepsMeanCodes: steps.map(r3), joinOK, ...(flicker ? { flicker } : {}) };
}

/** Runs `test` ("match" or "loops") on every scene; returns the results and a summary. */
export async function runCorpus(test: "match" | "loops", dir: string, filter: string[], say: (s: string) => void, picture: SavePicture = null) {
  const corpus = Corpus.at(dir);
  const renderer = await Renderer.create("rgba32float");
  const results = [];
  for (const s of await corpus.list(filter)) {
    let r: Record<string, unknown>;
    try { r = test === "match" ? await match(renderer, corpus, s, picture) : await loops(renderer, corpus, s); }
    catch (e) { r = { scene: s.name, ok: false, error: String(e) }; }
    results.push(r);
    say(`${test} ${s.name}: ${r.skipped ? "skipped" : r.ok ? "ok" : "FAIL"}${"maxCodes" in r ? ` (max ${r.maxCodes} codes)` : ""}${r.error ? ` ${r.error}` : ""}`);
  }
  const images = await renderer.imageDecoding();
  renderer.release();
  const failed = results.filter((r) => !r.ok).map((r) => r.scene);
  const skipped = results.filter((r) => r.skipped).map((r) => r.scene);
  return { test, scenes: results.length, failed, skipped, ok: failed.length === 0, images, results };
}
