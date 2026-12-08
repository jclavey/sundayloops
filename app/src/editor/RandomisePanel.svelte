<script lang="ts">
  // Randomise: six variations that keep to the brightness and flash limits; click one to use it.
  import { onDestroy, onMount } from "svelte";
  import { strengths } from "../core/randomiser";
  import Segmented from "../ui/Segmented.svelte";
  import type { AppState } from "./app.svelte";
  import { RandomiseState, variationCount } from "./randomise.svelte";

  let { app }: { app: AppState } = $props();
  const state = $derived(app.randomise ??= new RandomiseState(app.editor));
  const layer = $derived(app.editor.layer);

  onMount(() => { if (state.stale) state.start(); });
  onDestroy(() => state.stop());

  const footnote = $derived.by(() => {
    if (state.busy && state.items.length === 0) return "Finding variations that keep to the brightness and flash limits…";
    if (!state.busy && state.items.length < variationCount) {
      return state.items.length === 0 ? "No variation kept to the limits. Try a gentler strength." : `Only ${state.items.length} kept to the limits.`;
    }
    const locked = app.editor.project.layers.some((l) => l.isLocked);
    return "Click one to use it; More makes variations of what you have now." + (locked ? " Locked layers are left alone." : "");
  });
</script>

<div class="randomise">
  <div class="top">
    <div class="strength"><Segmented label="Strength" value={state.strength} change={(s) => { state.strength = s; state.start(); }}
      options={strengths.map((s) => ({ value: s, label: s[0].toUpperCase() + s.slice(1) }))} /></div>
    <select aria-label="Randomise" disabled={!layer} value={state.wholeProject ? "project" : "layer"}
      onchange={(e) => { state.wholeProject = e.currentTarget.value === "project"; state.start(); }}>
      <option value="project">Whole project</option>
      <option value="layer">{layer ? `Layer: ${layer.name}` : "Selected layer"}</option>
    </select>
  </div>
  <div class="grid">
    {#each Array.from({ length: variationCount }, (_, i) => i) as i (i)}
      {@const item = state.items[i]}
      {#if item}
        <button class="cell" class:chosen={state.applied !== null && state.applied === app.editor.project && item.variation.project === state.applied}
          title={`Use this variation (seed ${item.variation.seed})`} onclick={() => state.apply(item)}>
          <span class="thumb">{#if item.picture}<img src={item.picture} alt="" draggable="false" />{/if}</span>
        </button>
      {:else}
        <span class="thumb empty">{#if state.busy}<span class="spinner"></span>{/if}</span>
      {/if}
    {/each}
  </div>
  <div class="foot">
    <span class="caption">{footnote}</span>
    <button class="btn" onclick={() => state.start()}>More</button>
  </div>
</div>

<style>
  .randomise { width: 630px; display: flex; flex-direction: column; gap: 12px; }
  .top { display: flex; justify-content: space-between; gap: 12px; }
  .strength { width: 240px; }
  .grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; }
  .cell { padding: 0; border: none; background: none; border-radius: 6px; }
  .cell:hover .thumb { box-shadow: 0 0 0 2px var(--blue); }
  .cell.chosen .thumb { box-shadow: 0 0 0 2px var(--light-gold); }
  .empty { background: #0006; display: flex; align-items: center; justify-content: center; }
  .spinner { width: 16px; height: 16px; border-radius: 50%; border: 2px solid #ffffff30; border-top-color: #fff; animation: spin 0.8s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
  .foot { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
</style>
