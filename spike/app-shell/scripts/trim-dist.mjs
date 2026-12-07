// For a build to run elsewhere (Windows): Vite copies all of public/, including
// 180 MB of Metal reference frames. Keep the frames only for the scenes the
// parity check runs there; every scene keeps its scene.json.
import { lstatSync, readdirSync, rmSync } from "node:fs";
import { join } from "node:path";

const keep = new Set(["gradient-snow", "sprites", "linear-gradient"]);
const scenes = new URL("../dist/scenes/", import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, "$1");
// public/scenes is a link to spike/webgpu/scenes: delete only from a real copy, never through a link.
if (lstatSync(scenes.replace(/\/$/, "")).isSymbolicLink()) throw new Error("dist/scenes is a link, not a copy: not trimming");
for (const scene of readdirSync(scenes)) {
  if (keep.has(scene) || lstatSync(join(scenes, scene)).isSymbolicLink()) continue;
  for (const f of readdirSync(join(scenes, scene))) {
    if (f.endsWith(".f32") && !lstatSync(join(scenes, scene, f)).isSymbolicLink()) rmSync(join(scenes, scene, f));
  }
}
