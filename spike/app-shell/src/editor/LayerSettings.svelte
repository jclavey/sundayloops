<script lang="ts">
  // The selected layer's settings: name, opacity and blend, then its own
  // settings in their declared groups, each shown only when it applies.
  import { blendModes, groups, type BlendMode } from "../core/declarations";
  import { isVisible } from "../core/content";
  import type { Layer } from "../core/project";
  import type { Editor } from "./editor.svelte";
  import ParamControl from "./ParamControl.svelte";
  import { renderableTypes } from "../render/renderer";

  let { editor, layer }: { editor: Editor; layer: Layer } = $props();
  const isBackground = $derived(editor.project.layers[0]?.id === layer.id);
  const speedChange = $derived(editor.plan.speedRatios[layer.id]);
</script>

<h2>{layer.content.type.name}</h2>
{#if !renderableTypes.has(layer.content.type.id)}
  <p class="note">This layer type isn't ported to WebGPU in the spike, so it doesn't show in the preview.</p>
{/if}
<section>
  <div class="row"><label for="layer-name">Name</label>
    <input id="layer-name" value={layer.name} oninput={(e) => editor.setLayer(layer.id, { name: e.currentTarget.value }, "Rename Layer")} onchange={() => editor.endEdit()} /></div>
  {#if !isBackground}
    <div class="row"><label for="layer-opacity">Opacity</label>
      <div class="slider"><input id="layer-opacity" type="range" min="0" max="1" step="any" value={layer.opacity}
        oninput={(e) => editor.setLayer(layer.id, { opacity: +e.currentTarget.value }, "Opacity")} onchange={() => editor.endEdit()} />
        <span class="value">{Math.round(layer.opacity * 100)}%</span></div></div>
    <div class="row"><label for="layer-blend">Blend</label>
      <select id="layer-blend" value={layer.blendMode} onchange={(e) => { editor.setLayer(layer.id, { blendMode: e.currentTarget.value as BlendMode }, "Blend Mode"); editor.endEdit(); }}>
        {#each blendModes as b (b.id)}<option value={b.id}>{b.name}</option>{/each}
      </select></div>
  {/if}
</section>

{#each groups(layer.content.type) as g (g)}
  {@const specs = layer.content.type.params.filter((p) => p.group === g && isVisible(layer.content, p))}
  {#if specs.length}
    <section>
      <h3>{g}</h3>
      {#each specs as spec (spec.id)}<ParamControl {editor} {layer} {spec} />{/each}
      {#if g.startsWith("Motion") && speedChange !== undefined && Math.abs(speedChange - 1) > 0.0005}
        <p class="note">Speed adjusted {speedChange > 1 ? "+" : ""}{((speedChange - 1) * 100).toFixed(1)}% to loop.</p>
      {/if}
      {#if g.startsWith("Motion") && layer.content.type.motionNote}<p class="note">{layer.content.type.motionNote}</p>{/if}
    </section>
  {/if}
{/each}

<style>
  h2 { font-size: 1rem; margin: 0 0 0.5rem; }
  h3 { font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em; color: #888; margin: 0.8rem 0 0.3rem; }
  section { border-top: 1px solid #2a2a2a; padding-top: 0.3rem; }
  .row { display: grid; grid-template-columns: 6.5rem minmax(0, 1fr); align-items: center; gap: 0.5rem; margin: 0.3rem 0; }
  label { color: #aaa; }
  .slider { display: flex; align-items: center; gap: 0.5rem; }
  .slider input { flex: 1; min-width: 0; }
  .value { flex: none; width: 3.8rem; text-align: right; font-variant-numeric: tabular-nums; color: #ddd; }
  .note { color: #888; font-size: 0.85em; margin: 0.3rem 0; }
</style>
