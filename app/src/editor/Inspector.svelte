<script lang="ts">
  // The right-hand panel: the selected layer, or the whole design's own
  // settings when the layer list's top row is selected.
  import type { AppState } from "./app.svelte";
  import LayerInspector from "./LayerInspector.svelte";
  import ProjectInspector from "./ProjectInspector.svelte";

  let { app }: { app: AppState } = $props();
</script>

<div class="panel">
  <div class="scroll">
    {#if app.editor.layer}
      {#key app.editor.layer.id}<LayerInspector {app} layer={app.editor.layer} />{/key}
    {:else}
      <ProjectInspector {app} />
    {/if}
  </div>
</div>

<style>
  .panel { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  .scroll { flex: 1; min-height: 0; overflow-y: auto; }
</style>
