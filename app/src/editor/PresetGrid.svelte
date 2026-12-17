<script lang="ts">
  // The presets as pictures: the built-in ones by group, then the user's own.
  // Picking one starts a new project from it. In the preset dialog, and on the
  // start screen while there are no recent projects (design critique F32).
  import { builtInPresets, presetGroups, type Preset } from "../core/presets";
  import ContextMenu from "../ui/ContextMenu.svelte";
  import Thumb from "../ui/Thumb.svelte";
  import type { AppState } from "./app.svelte";
  import { presetThumb } from "./thumbs";

  let { app }: { app: AppState } = $props();
  const mine = $derived(app.userPresets.filter((p) => p.kind === "project"));
  const layerPresets = $derived(app.userPresets.filter((p) => p.kind === "layer"));
  const groups = $derived([...presetGroups.map((g) => ({ title: g, presets: builtInPresets.filter((p) => p.group === g) })),
    ...(mine.length ? [{ title: "Yours", presets: mine }] : [])]);

  function choose(p: Preset) {
    app.showPresets = false;
    if (app.doc) void app.doc.newFromPreset(p);
  }
</script>

{#each groups as g (g.title)}
  <h3>{g.title}</h3>
  <div class="grid">
    {#each g.presets as p (p.id)}
      {#snippet card()}
        <button class="card" title={p.summary} onclick={() => choose(p)}>
          <Thumb src={presetThumb(p)} alt={p.name} />
          <span class="name">{p.name}</span>
          <span class="caption summary">{p.summary}</span>
        </button>
      {/snippet}
      {#if p.path}
        <ContextMenu entries={() => [{ label: "Move to Trash", action: () => void app.deletePreset(p) }]}>{@render card()}</ContextMenu>
      {:else}
        {@render card()}
      {/if}
    {/each}
  </div>
{/each}
{#if layerPresets.length}<p class="caption">Your layer presets are under Add, below the layer list.</p>{/if}

<style>
  h3 { margin: 6px 0 8px; font-size: 13px; font-weight: 600; color: var(--text-2); }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 12px; margin-bottom: 14px; }
  .card { display: flex; flex-direction: column; gap: 4px; padding: 0; border: none; background: none; text-align: left; border-radius: 6px; }
  .card:hover :global(.thumb) { box-shadow: 0 0 0 2px var(--blue); }
  .name { font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .summary { display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; min-height: 2.7em; }
  p { margin: 0; }
</style>
