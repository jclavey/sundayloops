// A scripted slider drag, for measuring step 3 without a person: each display
// frame for a few seconds, one setting moves (as a drag does), through the
// same path as the slider (`Editor.setSetting`), while the preview plays. It
// records frame pacing and change-to-frame times, then checks the drag made
// one undo step. `test` names it: "drag" (snow density, on heavy.json),
// "drag-colour" (the gradient's colours, which rebuild nothing either), or
// "restack" (add and remove a layer each frame, the slow path).

import type { Editor } from "./editor.svelte";
import type { Preview, PreviewStats } from "../render/preview";

export interface DragResult { test: string; height: number; seconds: number; changes: number; stats: PreviewStats[]; undoSteps: number }

const frame = () => new Promise<number>((r) => requestAnimationFrame(r));

export async function dragTest(editor: Editor, preview: Preview, test: string, height = 540, seconds = 4): Promise<DragResult> {
  await editor.open("projects/heavy.json");
  preview.height = height;
  for (let i = 0; i < 60; i++) await frame();          // settle: kernels compiled, images loaded
  const stats: PreviewStats[] = [];
  preview.onStats = (s) => stats.push(s);
  const snow = editor.project.layers.find((l) => l.content.type.id === "snow")!;
  const bg = editor.project.layers[0];
  const start = performance.now();
  let changes = 0;
  editor.endEdit();
  while (performance.now() - start < seconds * 1000) {
    const t = (performance.now() - start) / (seconds * 1000);
    const wave = 0.5 - 0.5 * Math.cos(t * Math.PI * 4);
    if (test === "drag") editor.setSetting(snow.id, "density", 0.2 + 0.8 * wave, "Density");
    else if (test === "drag-colour") editor.setSetting(bg.id, "colors", [`#${Math.round(wave * 80).toString(16).padStart(2, "0")}1830`, "#0A0A18"], "Colours");
    else if (test === "restack") {
      if (changes % 2 === 0) editor.add("embers"); else editor.remove();
    }
    changes++;
    await frame();
  }
  editor.endEdit();
  // Count the undo steps the drag made (the project was just opened, so it had none).
  let undoSteps = 0;
  if (test !== "restack") while (editor.canUndo && undoSteps < 1000) { editor.undo(); undoSteps++; }
  for (let i = 0; i < 40; i++) await frame();
  return { test, height, seconds, changes, stats, undoSteps };
}
