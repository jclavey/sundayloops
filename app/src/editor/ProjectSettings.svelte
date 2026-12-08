<script lang="ts">
  // The project's own settings: palette and loop.
  import { palettes } from "../core/declarations";
  import { frameRates, type ExportSettings, type Variety } from "../core/project";
  import type { Editor } from "./editor.svelte";

  let { editor }: { editor: Editor } = $props();
  const p = $derived(editor.project);
</script>

<h2>Project</h2>
<section>
  <div class="row"><label for="proj-name">Name</label>
    <input id="proj-name" value={p.name} oninput={(e) => editor.setProject({ name: e.currentTarget.value }, "Rename")} onchange={() => editor.endEdit()} /></div>
</section>
<section>
  <h3>Palette</h3>
  <div class="row"><label for="proj-palette">Built-in</label>
    <select id="proj-palette" value={palettes.find((x) => x.colors.join() === p.palette.join())?.id ?? ""}
      onchange={(e) => { const np = palettes.find((x) => x.id === e.currentTarget.value); if (np) { editor.setProject({ palette: np.colors }, "Palette"); editor.endEdit(); } }}>
      <option value="" disabled>Custom</option>
      {#each palettes as np (np.id)}<option value={np.id}>{np.name}</option>{/each}
    </select></div>
  <div class="swatches">
    {#each p.palette as c, i (i)}
      <input type="color" value={c.toLowerCase()}
        oninput={(e) => { const next = [...p.palette]; next[i] = e.currentTarget.value.toUpperCase(); editor.setProject({ palette: next }, "Palette"); }}
        onchange={() => editor.endEdit()} />
    {/each}
  </div>
</section>
<section>
  <h3>Loop</h3>
  <div class="row"><label for="proj-variety">Length</label>
    <select id="proj-variety" value={p.loop.variety} onchange={(e) => { editor.setProject({ loop: { ...p.loop, variety: e.currentTarget.value as Variety } }, "Loop Length"); editor.endEdit(); }}>
      <option value="shorter">Shorter (about 10s)</option><option value="balanced">Balanced (about 20s)</option><option value="longer">Longer (about 30s)</option>
    </select></div>
  <div class="row"><label for="proj-max">No longer than</label>
    <select id="proj-max" value={String(p.loop.maxDuration ?? "")} onchange={(e) => { const v = e.currentTarget.value; editor.setProject({ loop: { ...p.loop, maxDuration: v ? +v : undefined } }, "Maximum Length"); editor.endEdit(); }}>
      <option value="">No limit</option>{#each [10, 15, 20, 30] as m (m)}<option value={String(m)}>{m}s</option>{/each}
    </select></div>
  <div class="row"><label for="proj-intensity">Motion</label>
    <div class="slider"><input id="proj-intensity" type="range" min="0" max="2" step="any" value={p.loop.motionIntensity}
      oninput={(e) => editor.setProject({ loop: { ...p.loop, motionIntensity: +e.currentTarget.value } }, "Motion Intensity")} onchange={() => editor.endEdit()} />
      <span class="value">{p.loop.motionIntensity.toFixed(2)}×</span></div></div>
  <p class="note">Loop: {editor.plan.duration.toFixed(2)}s, {editor.plan.frameCount} frames at {editor.plan.fps} fps.</p>
</section>

<section>
  <h3>Export</h3>
  <div class="row"><label for="exp-res">Size</label>
    <select id="exp-res" value={p.export.resolution} onchange={(e) => { editor.setProject({ export: { ...p.export, resolution: e.currentTarget.value as ExportSettings["resolution"] } }, "Export Size"); editor.endEdit(); }}>
      <option value="p1080">1080p</option><option value="p900">900p</option><option value="p720">720p</option><option value="p540">540p</option>
    </select></div>
  <div class="row"><label for="exp-fps">Frame rate</label>
    <select id="exp-fps" value={String(p.export.fps)} onchange={(e) => { editor.setProject({ export: { ...p.export, fps: +e.currentTarget.value } }, "Frame Rate"); editor.endEdit(); }}>
      {#each frameRates as f (f)}<option value={String(f)}>{f} fps</option>{/each}
    </select></div>
  <div class="row"><label for="exp-q">Quality</label>
    <select id="exp-q" value={p.export.quality} onchange={(e) => { editor.setProject({ export: { ...p.export, quality: e.currentTarget.value as ExportSettings["quality"] } }, "Quality"); editor.endEdit(); }}>
      <option value="standard">Standard</option><option value="high">High</option><option value="maximum">Maximum</option>
    </select></div>
</section>

<style>
  h2 { font-size: 1rem; margin: 0 0 0.5rem; }
  h3 { font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em; color: #888; margin: 0.8rem 0 0.3rem; }
  section { border-top: 1px solid #2a2a2a; padding-top: 0.3rem; }
  .row { display: grid; grid-template-columns: 6.5rem minmax(0, 1fr); align-items: center; gap: 0.5rem; margin: 0.3rem 0; }
  label { color: #aaa; }
  .slider { display: flex; align-items: center; gap: 0.5rem; }
  .slider input { flex: 1; min-width: 0; }
  .value { flex: none; width: 3.8rem; text-align: right; font-variant-numeric: tabular-nums; color: #ddd; }
  .swatches { display: flex; gap: 0.3rem; }
  input[type="color"] { width: 2.2rem; height: 1.6rem; padding: 0; border: 1px solid #444; background: none; }
  .note { color: #888; font-size: 0.85em; }
</style>
