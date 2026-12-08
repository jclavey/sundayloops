// What the checks share: a renderer showing a project, and frames read back.

import { buildScene } from "../core/scene";
import type { Project } from "../core/project";
import type { LoopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import { Renderer } from "../render/renderer";

let checksRenderer: Promise<Renderer> | null = null;

/** A renderer for the checks (32-bit float, so frames read back exactly), on the app's GPU device. */
export function renderer(): Promise<Renderer> {
  return (checksRenderer ??= Renderer.create("rgba32float"));
}

/** Makes `project` current on `renderer`, at `plan`. */
export async function showProject(r: Renderer, project: Project, plan: LoopPlan, assets: AssetSource) {
  await r.setScene(buildScene(project, plan), assets);
}

/** A layer on its own, as the loop checks see it: opaque, normal blend, visible (MotionMeasure.solo). */
export function solo(project: Project, index: number): Project {
  return { ...project, layers: [{ ...project.layers[index], opacity: 1, blendMode: "normal", isVisible: true }] };
}

/** Mean absolute difference over RGB of two RGBA frames. */
export function meanAbsDiff(a: Float32Array, b: Float32Array): number {
  let sum = 0;
  for (let i = 0; i < a.length; i += 4) sum += Math.abs(a[i] - b[i]) + Math.abs(a[i + 1] - b[i + 1]) + Math.abs(a[i + 2] - b[i + 2]);
  return sum / ((a.length / 4) * 3);
}
