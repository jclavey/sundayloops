// Scripted check of step 4 (SUNDAYLOOPS_RUN=files SUNDAYLOOPS_ARGS=dir=<folder>), through
// the document's own code but without the dialogs. <folder> holds
// swift.sundayloop (a project file the Mac app's code wrote) and images to
// import. It opens it, checks the project reads back byte for byte (but for
// its name, which is the file's), imports the images, uses one, and saves as
// ts-save.sundayloop, for looptool to read afterwards.

import { invoke } from "@tauri-apps/api/core";
import { encodeProject } from "../core/file";
import type { Editor } from "../editor/editor.svelte";
import type { Document } from "./document.svelte";

export async function checkFiles(doc: Document, editor: Editor, dir: string) {
  const out: Record<string, unknown> = {};
  await doc.open(`${dir}/swift.sundayloop`);
  const { json } = await invoke<{ json: string }>("read_project", { path: `${dir}/swift.sundayloop` });
  out.opened = editor.project.name;
  out.namedAfterFile = editor.project.name === "swift";
  // The stored name (the Mac app's) aside, which opening replaces with the file's.
  out.readsBackExactly = encodeProject({ ...editor.project, name: (JSON.parse(json) as { name: string }).name }) === json;
  out.assetsBefore = await editor.assets.list();
  const imported: Record<string, string> = {};
  for (const f of ["small.png", "big-alpha.png", "big-photo.jpg"]) {
    const t = performance.now();
    imported[f] = await doc.importImageFrom(`${dir}/${f}`);
    out[`importMs ${f}`] = Math.round(performance.now() - t);
  }
  out.imported = imported;
  const sprites = editor.project.layers.find((l) => l.content.type.id === "sprites");
  if (sprites) { editor.setSetting(sprites.id, "sprite", imported["big-alpha.png"], "Image"); editor.endEdit(); }
  const t = performance.now();
  await doc.saveAsPath(`${dir}/ts-save.sundayloop`);
  out.saveMs = Math.round(performance.now() - t);
  out.assetsAfter = await editor.assets.list();
  return out;
}
