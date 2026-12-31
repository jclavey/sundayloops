<script lang="ts">
  // The right-hand panel: the selected layer, or the whole design's own
  // settings when the layer list's top row is selected. Randomise takes it
  // over while open (design critique F7), so the preview stays in view.
  import type { AppState } from "./app.svelte";
  import LayerInspector from "./LayerInspector.svelte";
  import ProjectInspector from "./ProjectInspector.svelte";
  import RandomisePanel from "./RandomisePanel.svelte";

  /** `sideBySide`: the iPad in landscape, where the inspector is wide and short: its sections in columns. */
  let { app, sideBySide = false }: { app: AppState; sideBySide?: boolean } = $props();
</script>

<!-- Escape closes it, unless it closes something on top first (checked before that goes: capture). -->
<svelte:window onkeydowncapture={(e) => { if (e.key === "Escape" && app.showRandomise && !document.querySelector("[role=dialog], [data-popover-content], [data-menu-content]")) app.showRandomise = false; }} />

<div class="panel" class:side-by-side={sideBySide}>
  <div class="scroll">
    {#if app.showRandomise}
      <div class="randomise">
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
  /* Side by side: the layer's or the design's sections flow into columns, with the name
     and captions under it across the top. A long section (six or more items) may go on in
     the next column, but only between its settings, and never straight after its heading.
     Blocks rather than flex columns, which don't split across columns everywhere. */
  .side-by-side .scroll > :global(.inspector) { display: block; columns: 260px; column-gap: 28px; }
  .side-by-side .scroll > :global(.inspector > *) { margin-bottom: 14px; }
  .side-by-side .scroll > :global(.inspector > :not(section)) { column-span: all; }
  /* The layer's name field spans only as a block (WebKit); full width, as in a column. */
  .side-by-side .scroll > :global(.inspector > input) { display: block; box-sizing: border-box; width: calc(100% + 8px); }
  .side-by-side .scroll > :global(.inspector > section) { display: block; }
  .side-by-side .scroll > :global(.inspector > section:not(:has(> :nth-child(6)))) { break-inside: avoid; }
  .side-by-side .scroll > :global(.inspector > section > *) { break-inside: avoid; }
  .side-by-side .scroll > :global(.inspector > section > * + *) { margin-top: 8px; }
  .side-by-side .scroll > :global(.inspector > section > h3) { break-after: avoid; }
  /* Randomise, wide: the variations in as many columns as fit; its controls at their usual width. */
  .side-by-side .randomise :global(.grid) { grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); }
  .side-by-side .randomise :global(:is(.head, .top, .foot)) { max-width: 420px; }
</style>
