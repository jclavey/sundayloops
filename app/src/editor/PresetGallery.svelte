<script lang="ts">
  // Start a new project from a preset: the built-in ones by group, then the user's own (PresetGallery).
  import { builtInPresets, presetGroups, type Preset } from "../core/presets";
  import ContextMenu from "../ui/ContextMenu.svelte";
  import Dialog from "../ui/Dialog.svelte";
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

<Dialog bind:open={app.showPresets} width="820px" height="600px" label="Start from a preset">
  <div class="head"><h2>Start from a preset</h2></div>
  <div class="scroll">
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
  </div>
  <!-- Picking a card is the action, so there's no gold button: only the way out, bottom right like every dialog's. -->
  <div class="actions foot"><button class="btn" onclick={() => (app.showPresets = false)}>Cancel</button></div>
</Dialog>

<style>
  .head { padding: 16px; }
  .foot { padding: 10px 16px; border-top: 1px solid var(--line-soft); }
  .scroll { flex: 1; min-height: 0; overflow-y: auto; padding: 0 16px 16px; }
  h3 { margin: 6px 0 8px; font-size: 13px; font-weight: 600; color: var(--text-2); }
  .grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; margin-bottom: 14px; }
  .card { display: flex; flex-direction: column; gap: 4px; padding: 0; border: none; background: none; text-align: left; border-radius: 6px; }
  .card:hover :global(.thumb) { box-shadow: 0 0 0 2px var(--blue); }
  .name { font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .summary { display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; min-height: 2.7em; }
  p { margin: 0; }
</style>
