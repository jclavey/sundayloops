<script lang="ts">
  // The right-hand panel: the selected layer, or the project's own settings.
  import Segmented from "../ui/Segmented.svelte";
  import type { AppState } from "./app.svelte";
  import LayerInspector from "./LayerInspector.svelte";
  import ProjectInspector from "./ProjectInspector.svelte";

  let { app }: { app: AppState } = $props();
</script>

<div class="panel">
  <div class="tabs">
    <Segmented label="Inspector" value={app.inspectorTab} change={(t) => (app.inspectorTab = t)}
      options={[{ value: "layer", label: "Layer" }, { value: "project", label: "Project" }]} />
  </div>
  <div class="scroll">
    {#if app.inspectorTab === "project"}
      <ProjectInspector {app} />
    {:else if app.editor.layer}
      {#key app.editor.layer.id}<LayerInspector {app} layer={app.editor.layer} />{/key}
    {:else}
      <p class="muted none">Select a layer</p>
    {/if}
  </div>
</div>

<style>
  .panel { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  .tabs { padding: 10px 14px 0; }
  .scroll { flex: 1; min-height: 0; overflow-y: auto; }
  .none { padding: 14px; }
</style>
