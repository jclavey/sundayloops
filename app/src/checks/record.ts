// Records the reference corpus (milestone 5, part 0): the app's own renderer's
// frames of every reference scene (src/checks/referenceScenes.ts), on this
// Mac's AMD, in the format of the Metal corpus, so `match`, `loops` and
// `checks` run on it unchanged (scenes=checks/references):
//
//   scenes.json         the list: name, phases, size, the plan, the checks'
//                       figures (limits, comfort, loop, motion) and when, on
//                       which GPU and at which commit each was recorded
//   NAME/project.json   NAME/assets/…   NAME/ref-0.3700.rgb16 (16-bit RGB,
//                       little-endian, rows from the top, clamped to 0..1)
//
// The references are frozen: a scene already recorded is kept as it is, unless
// it is named in `replace` (names, or parts of them; "all" for every one).
// So a new layer type is recorded by running this once, and a deliberate
// change to a kernel by naming its scenes, with the reason in the commit. Scenes
// no longer made (a setting value removed, say) are dropped from the list.
//
// Each run also draws a contact sheet for each group it recorded into (a type,
// the presets, the blend modes…): every scene of the group at each phase, to
// look at before the frames are accepted.

import { invoke } from "@tauri-apps/api/core";
import { comfortCheck, comfortPasses, comfortProblems } from "./comfort";
import { Corpus, type CorpusScene } from "./corpus";
import { loopCheck, loopCheckPasses } from "./loopCheck";
import { measureMotion, motionSummary } from "./motion";
import { referenceScenes, type ReferenceScene } from "./referenceScenes";
import { encodeProject } from "../core/file";
import { problems } from "../core/limits";
import { projectImages } from "../core/project";
import { buildScene } from "../core/scene";
import { loopPlan } from "../core/solver";
import { gpuInfo, Renderer } from "../render/renderer";

export const referenceSize = { width: 640, height: 360 };

export interface RecordOptions {
  /** The corpus folder (checks/references). */
  out: string;
  /** The test images (photo.png, alpha.png). */
  images: string;
  /** The example projects' files (Examples/*.json). */
  examples: string[];
  /** Scenes to record again even if recorded: parts of names, or "all". */
  replace: string[];
  /** Only these scenes (parts of names); all if empty. */
  only: string[];
  /** The commit the build was made from, to note beside each recording. */
  commit: string;
  /** Contact sheets for every group, not only those recorded into. */
  allSheets: boolean;
}

type Entry = CorpusScene & { checks: unknown; recorded: { at: string; gpu: string; commit: string } };

const sepOf = (dir: string) => (dir.includes("\\") ? "\\" : "/");
const join = (dir: string, ...parts: string[]) => [dir, ...parts].join(sepOf(dir));
const baseName = (path: string) => path.slice(Math.max(path.lastIndexOf("/"), path.lastIndexOf("\\")) + 1);

async function write(folder: string, name: string, bytes: ArrayBuffer | Uint8Array) {
  await invoke("write_asset", bytes, { headers: { folder: encodeURIComponent(folder), name: encodeURIComponent(name) } });
}

/** RGBA floats as the corpus's 16-bit RGB. */
export function toRGB16(px: Float32Array, pixels: number): Uint8Array {
  const out = new Uint8Array(pixels * 6);
  const view = new DataView(out.buffer);
  for (let i = 0; i < pixels; i++) {
    for (let c = 0; c < 3; c++) view.setUint16((i * 3 + c) * 2, Math.round(Math.min(Math.max(px[i * 4 + c], 0), 1) * 65535), true);
  }
  return out;
}

/** The group a scene's contact sheet is: the type for type scenes, else the kind. */
export const groupOf = (name: string) => (name.startsWith("type-") ? name.split("-").slice(0, 2).join("-") : name.split("-")[0]);

const matches = (name: string, parts: string[]) => parts.some((p) => p === "all" || name.includes(p));

export async function record(o: RecordOptions, say: (s: string) => void, saveResult: (name: string, bytes: ArrayBuffer) => Promise<void>) {
  const examples = [];
  for (const path of o.examples) {
    examples.push({ file: baseName(path), text: new TextDecoder().decode(await invoke<ArrayBuffer>("read_file", { path })) });
  }
  const scenes = referenceScenes(examples).filter((s) => !o.only.length || matches(s.name, o.only));
  const corpus = Corpus.at(o.out);
  let old: Entry[] = [];
  try { old = (await corpus.list([])) as Entry[]; } catch { say("record: no scenes.json yet: a new corpus"); }
  const byName = new Map(old.map((e) => [e.name, e]));

  const renderer = await Renderer.create("rgba32float");
  const at = new Date().toISOString();
  const recorded: string[] = [], kept: string[] = [], failed: { scene: string; error: string }[] = [];
  const entries = new Map<string, Entry>();
  for (const s of scenes) {
    const before = byName.get(s.name);
    if (before && !matches(s.name, o.replace)) { entries.set(s.name, before); kept.push(s.name); continue; }
    try {
      entries.set(s.name, await recordOne(renderer, corpus, o, s, at));
      recorded.push(s.name);
      say(`record ${s.name}: ${before ? "recorded again" : "recorded"}`);
    } catch (e) {
      failed.push({ scene: s.name, error: String(e) });
      if (before) entries.set(s.name, before);
      say(`record ${s.name}: FAILED ${e}`);
    }
  }
  // With `only`, the scenes not made this run stay as they were.
  const made = new Set(referenceScenes(examples).map((s) => s.name));
  for (const e of old) if (!entries.has(e.name) && made.has(e.name)) entries.set(e.name, e);
  const dropped = old.filter((e) => !made.has(e.name)).map((e) => e.name);
  const order = referenceScenes(examples).map((s) => s.name).filter((n) => entries.has(n));
  const list = order.map((n) => entries.get(n)!);
  await write(o.out, "scenes.json", new TextEncoder().encode(JSON.stringify({ renderer: gpuInfo, scenes: list }, null, 1)));

  // Contact sheets.
  const groups = [...new Set(list.map((e) => groupOf(e.name)))].filter((g) => o.allSheets || recorded.some((n) => groupOf(n) === g));
  for (const g of groups) {
    const png = await contactSheet(corpus, list.filter((e) => groupOf(e.name) === g));
    await saveResult(`sheet-${g}.png`, await png.arrayBuffer());
  }
  renderer.release();
  say(`record: ${recorded.length} recorded, ${kept.length} kept, ${failed.length} failed${dropped.length ? `, dropped ${dropped.join(", ")}` : ""}; ${groups.length} contact sheets`);
  return { test: "record", out: o.out, gpu: gpuInfo, commit: o.commit, recorded, kept: kept.length, failed, dropped, sheets: groups, ok: failed.length === 0 };
}

async function recordOne(renderer: Renderer, corpus: Corpus, o: RecordOptions, s: ReferenceScene, at: string): Promise<Entry> {
  const dir = join(o.out, s.name);
  const p = s.project;
  await write(dir, "project.json", new TextEncoder().encode(encodeProject(p)));
  for (const image of new Set(projectImages(p))) {
    const bytes = await invoke<ArrayBuffer>("read_file", { path: join(o.images, image) });
    await write(join(dir, "assets"), image, bytes);
  }
  const plan = loopPlan(p);
  const assets = corpus.assets(s.name);
  await renderer.setScene(buildScene(p, plan), assets);
  const settingsProblems = Object.entries(renderer.problems);
  renderer.problems = {};
  if (settingsProblems.length) throw new Error(`settings the kernels don't take: ${JSON.stringify(settingsProblems)}`);
  const { width, height } = referenceSize;
  for (const phase of s.phases) {
    const px = await renderer.readPixels(phase, width, height);
    await write(dir, `ref-${phase.toFixed(4)}.rgb16`, toRGB16(px, width * height));
  }
  // The checks' figures, for `checks` to compare with later (as Swift's in the Metal corpus).
  const c = await comfortCheck(renderer, p, plan, assets);
  const l = await loopCheck(renderer, p, plan, assets);
  const m = await measureMotion(renderer, p, plan, assets);
  const checks = {
    limits: problems(p).map(({ path, message }) => ({ path, message })),
    comfort: { ...c, passes: comfortPasses(c), problems: comfortProblems(c) },
    loop: { ...l, passes: loopCheckPasses(l) },
    motion: { ...m, summary: motionSummary(m) },
  };
  return { name: s.name, phases: s.phases, width, height, duration: plan.duration, fps: plan.fps, frameCount: plan.frameCount,
           checks, recorded: { at, gpu: gpuInfo, commit: o.commit } };
}

/** Every scene of a group at each of its phases, half size, named, as a PNG. */
async function contactSheet(corpus: Corpus, entries: Entry[]): Promise<Blob> {
  const tw = referenceSize.width / 2, th = referenceSize.height / 2, label = 18, gap = 6;
  const tiles = entries.flatMap((e) => e.phases.map((phase) => ({ e, phase })));
  const cols = Math.min(tiles.length, entries.every((e) => e.phases.length === 3) ? 3 : 4);
  const rows = Math.ceil(tiles.length / cols);
  const canvas = new OffscreenCanvas(cols * (tw + gap) + gap, rows * (th + label + gap) + gap);
  const ctx = canvas.getContext("2d")!;
  ctx.fillStyle = "#202020";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.font = "12px -apple-system, Segoe UI, sans-serif";
  for (const [i, { e, phase }] of tiles.entries()) {
    const x = gap + (i % cols) * (tw + gap), y = gap + Math.floor(i / cols) * (th + label + gap);
    const ref = new DataView(await corpus.bytes(`${e.name}/ref-${phase.toFixed(4)}.rgb16`));
    const img = ctx.createImageData(tw, th);
    for (let ty = 0; ty < th; ty++) {
      for (let tx = 0; tx < tw; tx++) {
        for (let c = 0; c < 3; c++) {
          let sum = 0;
          for (const [dx, dy] of [[0, 0], [1, 0], [0, 1], [1, 1]]) sum += ref.getUint16((((ty * 2 + dy) * e.width + tx * 2 + dx) * 3 + c) * 2, true);
          img.data[(ty * tw + tx) * 4 + c] = Math.round((sum / 4 / 65535) * 255);
        }
        img.data[(ty * tw + tx) * 4 + 3] = 255;
      }
    }
    ctx.putImageData(img, x, y + label);
    ctx.fillStyle = "#d0d0d0";
    ctx.fillText(`${e.name}${e.phases.length > 1 ? ` @ ${phase}` : ""}  ${Math.round(e.duration * 10) / 10}s ${e.fps}fps`, x, y + 13);
  }
  return canvas.convertToBlob({ type: "image/png" });
}
