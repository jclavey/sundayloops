// Brightness and flash checks on rendered frames (LoopRender/ComfortCheck.swift),
// for changes made by the AI assistant's tools and by Randomise (the setting
// checks are `core/limits.ts`).
//
// - Brightness: the brightest frame's average relative luminance, so white
//   lyrics stay readable on top.
// - Flashing: WCAG 2's general and red flash thresholds. A transition is a
//   swing in relative luminance of at least 0.1 with the darker side below
//   0.8 (for red: a swing of 20 in saturated red, (R − G − B) × 320 where
//   R / (R + G + B) ≥ 0.8). More than three flashes (six transitions) in any
//   one second fails, over more than a tenth of the frame at once (WCAG's
//   quarter of a 10° field at a typical distance).
//
// The whole loop is rendered at the plan's frame rate, small, and averaged
// into cells on the GPU (`Renderer.comfortCells`), so small moving particles
// count by the area they cover rather than flickering as they cross pixel
// centres. Windows wrap round the join.

import type { Project } from "../core/project";
import type { LoopPlan } from "../core/solver";
import { cformat } from "../core/format";
import type { Renderer } from "../render/renderer";
import type { AssetSource } from "../files/assets";
import { showProject } from "./render";

export interface ComfortResult {
  /** Average relative luminance (linear, 0–1) of the brightest frame. */
  brightestMean: number;
  brightestFrame: number;
  /** Largest fraction of the frame flashing at once, over any one-second window. */
  flashArea: number;
  redFlashArea: number;
  frameRate: number;
}

/** White text on this keeps WCAG's 3:1 contrast for large text: (1 + 0.05) / (0.3 + 0.05) = 3. A mid-grey frame (#808080) is 0.22. */
export const maxMeanLuminance = 0.3;
export const maxFlashArea = 0.1;
/** Render size, averaged in 4×4 blocks: 48×27 cells. */
export const renderSize = { width: 192, height: 108 };
const block = 4;

export const brightnessPasses = (r: ComfortResult) => r.brightestMean <= maxMeanLuminance;
export const flashPasses = (r: ComfortResult) => r.flashArea <= maxFlashArea && r.redFlashArea <= maxFlashArea;
export const comfortPasses = (r: ComfortResult) => brightnessPasses(r) && flashPasses(r);

/** Each failed check, said so that whoever made the change can fix it (Swift's words). */
export function comfortProblems(r: ComfortResult): string[] {
  const out: string[] = [];
  if (!brightnessPasses(r)) {
    out.push(`too bright for lyrics on top: the brightest moment (at ${cformat("%.1f", r.brightestFrame / r.frameRate)}s) averages ${cformat("%.2f", r.brightestMean)} relative luminance; the limit is ${cformat("%.2f", maxMeanLuminance)}. Darken the background, lower opacities or intensities, or use darker colours`);
  }
  if (r.flashArea > maxFlashArea) {
    out.push(`flashes: ${cformat("%.0f", r.flashArea * 100)}% of the frame changes brightness more than three times a second (the limit is ${cformat("%.0f", maxFlashArea * 100)}%). Slow the flicker, twinkle or speed, or make it fainter`);
  }
  if (r.redFlashArea > maxFlashArea) {
    out.push(`red flashes: ${cformat("%.0f", r.redFlashArea * 100)}% of the frame flashes saturated red more than three times a second (the limit is ${cformat("%.0f", maxFlashArea * 100)}%)`);
  }
  return out;
}

export function describeComfort(r: ComfortResult): string {
  return `brightest ${cformat("%.3f", r.brightestMean)} (frame ${r.brightestFrame}), flash area ${cformat("%.3f", r.flashArea)}, red flash area ${cformat("%.3f", r.redFlashArea)}: ${comfortPasses(r) ? "pass" : "FAIL"}`;
}

/** Renders the whole loop of `project` and measures it. */
export async function comfortCheck(renderer: Renderer, project: Project, plan: LoopPlan, assets: AssetSource): Promise<ComfortResult> {
  await showProject(renderer, project, plan, assets);
  const { width: w, height: h } = renderSize;
  const n = plan.frameCount, fps = plan.fps;
  const cells = Math.floor(w / block) * Math.floor(h / block);
  const phases = Array.from({ length: n }, (_, f) => f / n);
  const data = await renderer.comfortCells(phases, w, h, block);
  return measureOffThread(data, n, cells, fps);
}

let worker: Worker | null | undefined;
let nextId = 0;
const waiting = new Map<number, (r: ComfortResult) => void>();

/** `measure` in a worker where there is one (the app), else here (tests). */
function measureOffThread(data: Float32Array, n: number, cells: number, fps: number): Promise<ComfortResult> {
  if (worker === undefined) {
    try {
      worker = typeof Worker === "undefined" ? null : new Worker(new URL("./comfortWorker.ts", import.meta.url), { type: "module" });
      worker?.addEventListener("message", (e: MessageEvent<{ id: number; result: ComfortResult }>) => {
        waiting.get(e.data.id)?.(e.data.result);
        waiting.delete(e.data.id);
      });
    } catch { worker = null; }
  }
  if (!worker) return Promise.resolve(measure(data, n, cells, fps));
  const id = nextId++;
  return new Promise((resolve) => {
    waiting.set(id, resolve);
    worker!.postMessage({ id, data, n, cells, fps }, [data.buffer]);
  });
}

/** The result from cells (frame-major (luminance, red) pairs), as ComfortCheck.run. */
export function measure(data: Float32Array, n: number, cells: number, fps: number): ComfortResult {
  const lum = new Float32Array(n * cells), red = new Float32Array(n * cells);
  for (let i = 0; i < n * cells; i++) { lum[i] = data[2 * i]; red[i] = data[2 * i + 1]; }
  let brightest = 0, brightestFrame = 0;
  for (let f = 0; f < n; f++) {
    let sum = 0;
    for (let c = 0; c < cells; c++) sum += lum[f * cells + c];
    const mean = sum / cells;
    if (mean > brightest) { brightest = mean; brightestFrame = f; }
  }
  return {
    brightestMean: brightest, brightestFrame, frameRate: fps,
    flashArea: flashArea(lum, n, cells, fps, 0.1, 0.8),
    redFlashArea: flashArea(red, n, cells, fps, 20, undefined),
  };
}

/** WCAG's red flash measure: (R − G − B) × 320, floored at 0, for saturated red only (linear RGB). The GPU computes it per pixel; this copy is for tests. */
export function redValue([r, g, b]: [number, number, number]): number {
  const total = r + g + b;
  if (!(total > 0) || r / total < 0.8) return 0;
  return Math.max(0, r - g - b) * 320;
}

/**
 * Largest fraction of cells with more than six transitions in the same
 * one-second window. `values` is frames × cells, frame-major; the loop wraps,
 * so the series is run twice and transitions counted in the second pass.
 * Values are 32-bit, as on the GPU and in Swift, so swings are judged the same.
 */
export function flashArea(values: Float32Array, n: number, cells: number, fps: number, swing: number, darkerBelow: number | undefined): number {
  const window = fps, allowed = 6;
  const f32 = Math.fround;
  const sw = f32(swing);
  // failing[s]: cells flashing too often in the window starting at frame s.
  const failing = new Int32Array(n + 1);
  const bad = new Uint8Array(n);
  const times: number[] = [];
  for (let c = 0; c < cells; c++) {
    times.length = 0;
    // Zigzag with hysteresis: a transition is confirmed when the value moves
    // `swing` back from the extreme since the last one.
    let lo = values[c], hi = values[c], ext = values[c], dir = 0;
    for (let i = 0; i < 2 * n; i++) {
      const f = i % n;
      const v = values[f * cells + c];
      let a: number | undefined, b: number | undefined;
      if (dir === 0) {
        lo = Math.min(lo, v); hi = Math.max(hi, v);
        if (f32(v - lo) >= sw) { dir = 1; a = lo; b = v; ext = v; }
        else if (f32(hi - v) >= sw) { dir = -1; a = hi; b = v; ext = v; }
      } else if (dir === 1) {
        if (v > ext) ext = v; else if (f32(ext - v) >= sw) { a = ext; b = v; dir = -1; ext = v; }
      } else {
        if (v < ext) ext = v; else if (f32(v - ext) >= sw) { a = ext; b = v; dir = 1; ext = v; }
      }
      if (a !== undefined && b !== undefined && i >= n && (darkerBelow === undefined || Math.min(a, b) < f32(darkerBelow))) times.push(f);
    }
    if (times.length <= allowed) continue;
    // Windows [s, s + window) holding transitions k ... k + allowed. Unwrapped,
    // transition k + allowed comes `span` frames after k.
    bad.fill(0);
    const m = times.length;
    for (let k = 0; k < m; k++) {
      const j = k + allowed;
      const span = j < m ? times[j] - times[k] : times[j - m] + n - times[k];
      if (!(j < m + m) || span >= window || span >= n) continue;
      // Starts from times[k] - (window - 1 - span) through times[k].
      for (let s = times[k] - (window - 1 - span); s <= times[k]; s++) bad[((s % n) + n) % n] = 1;
    }
    for (let s = 0; s < n; s++) if (bad[s]) failing[s]++;
  }
  let worst = 0;
  for (let s = 0; s <= n; s++) worst = Math.max(worst, failing[s]);
  return worst / cells;
}
