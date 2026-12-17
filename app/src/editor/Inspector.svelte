<script lang="ts">
  // The right-hand panel: the selected layer, or the whole design's own
  // settings when the layer list's top row is selected. Randomise takes it
  // over while open (design critique F7), so the preview stays in view.
  import type { AppState } from "./app.svelte";
  import LayerInspector from "./LayerInspector.svelte";
  import ProjectInspector from "./ProjectInspector.svelte";
  import RandomisePanel from "./RandomisePanel.svelte";

  let { app }: { app: AppState } = $props();
</script>

<!-- Escape closes it, unless it closes something on top first (checked before that goes: capture). -->
<svelte:window onkeydowncapture={(e) => { if (e.key === "Escape" && app.showRandomise && !document.querySelector("[role=dialog], [data-popover-content], [data-menu-content]")) app.showRandomise = false; }} />

<div class="panel">
  <div class="scroll">
    {#if app.showRandomise}
      <div class="randomise">
        <div class="head">
          <h2>Randomise</h2>
          <button class="btn small" onclick={() => (app.showRandomise = false)}>Done</button>
        </div>
        <RandomisePanel {app} />
      </div>
    {:else if app.editor.layer}
      {#key app.editor.layer.id}<LayerInspector {app} layer={app.editor.layer} />{/key}
    {:else}
      <ProjectInspector {app} />
    {/if}
  </div>
</div>

<style>
  .panel { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  .scroll { flex: 1; min-height: 0; overflow-y: auto; }
  .randomise { padding: 14px; display: flex; flex-direction: column; gap: 12px; }
  .head { display: flex; align-items: center; justify-content: space-between; }
  h2 { margin: 0; font-size: 14px; font-weight: 600; line-height: 26px; }
</style>
