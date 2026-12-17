<script lang="ts">
  // Randomise: up to six variations that stay dark enough for lyrics, don't flash and keep
  // to the settings' limits; click one to use it. Only those found are shown, then a tile
  // saying why the others weren't kept, with advice that depends on the strength.
  import { onDestroy, onMount } from "svelte";
  import { strengths } from "../core/randomiser";
  import Segmented from "../ui/Segmented.svelte";
  import type { AppState } from "./app.svelte";
  import { RandomiseState, variationCount } from "./randomise.svelte";
  import { advice, whyNotKept } from "./randomiseText";

  let { app }: { app: AppState } = $props();
  const state = $derived(app.randomise ??= new RandomiseState(app.editor));
  const layer = $derived(app.editor.layer);

  onMount(() => { state.markOpened(); if (state.stale) state.start(); });
  onDestroy(() => state.stop());

  const found = $derived(state.kept);
  /** Finished with fewer than asked for: a tile explains. */
  const short = $derived(!state.busy && found < variationCount);
  const footnote = $derived.by(() => {
    if (state.busy) return "Finding variations that stay dark enough for lyrics and don't flash…";
    if (short) return advice(state.strength, state.rejected);
    const locked = app.editor.project.layers.some((l) => l.isLocked);
    return "Click one to use it. More makes new ones from what you have now." + (locked ? " Locked layers are left alone." : "");
  });
</script>

<div class="randomise">
  <div class="head">
    <h2>Randomise</h2>
    <span class="buttons">
      <button class="btn small" disabled={!state.canReset} title="Back to the design as it was when you opened Randomise"
        onclick={() => state.reset()}>Reset</button>
      <button class="btn small" onclick={() => (app.showRandomise = false)}>Done</button>
    </span>
  </div>
  <div class="top">
    <div class="strength"><Segmented label="Strength" value={state.strength} change={(s) => { state.strength = s; state.start(); }}
      options={strengths.map((s) => ({ value: s, label: s[0].toUpperCase() + s.slice(1) }))} /></div>
    <select aria-label="Randomise" disabled={!layer} value={state.wholeProject ? "project" : "layer"}
      onchange={(e) => { state.wholeProject = e.currentTarget.value === "project"; state.start(); }}>
      <option value="project">Whole design</option>
      <option value="layer">{layer ? `Layer: ${layer.name}` : "Selected layer"}</option>
    </select>
  </div>
  <div class="grid">
    {#each state.items as item, i (item.id)}
      <button class="cell" class:chosen={state.applied !== null && state.applied === app.editor.project && item.variation.project === state.applied}
        aria-label={`Variation ${i + 1}`} title={`Use this variation (seed ${item.variation.seed})`} onclick={() => state.apply(item)}>
        <span class="thumb">{#if item.picture}<img src={item.picture} alt="" draggable="false" />{/if}</span>
      </button>
    {/each}
    {#each Array.from({ length: Math.max(0, found - state.items.length) }) as _, i (i)}<span class="thumb pending"></span>{/each}
    {#if state.busy}
      <span class="thumb pending" role="status" aria-label="Finding variations"><span class="spinner"></span></span>
    {:else if short}
      <div class="thumb note" role="status" class:alone={found === 0}>
        <strong>{found === 0 ? "No variation was kept." : `${found} of ${variationCount} kept.`}</strong>
        <span>{whyNotKept(state.rejected) || "The others changed nothing."}</span>
      </div>
    {/if}
  </div>
  <div class="foot">
    <span class="caption">{footnote}</span>
    <button class="btn" onclick={() => state.start()}>More</button>
  </div>
</div>

<style>
  /* In the inspector's column (F7), so the preview stays in view. */
  .randomise { display: flex; flex-direction: column; gap: 12px; }
  .head { display: flex; align-items: center; justify-content: space-between; }
  .buttons { display: flex; gap: 6px; }
  h2 { margin: 0; font-size: 14px; font-weight: 600; line-height: 26px; }
  .top { display: flex; flex-direction: column; gap: 8px; }
  .grid { display: grid; grid-template-columns: repeat(2, 1fr); gap: 8px; }
  .cell { padding: 0; border: none; background: none; border-radius: 6px; }
  .cell:hover .thumb { box-shadow: 0 0 0 2px var(--blue); }
  .cell.chosen .thumb { box-shadow: 0 0 0 2px var(--light-gold); }
  .pending { background: #0006; display: flex; align-items: center; justify-content: center; }
  .note { background: var(--panel-2); box-shadow: inset 0 0 0 1px var(--line); box-sizing: border-box; padding: 10px 12px;
    display: flex; flex-direction: column; justify-content: center; gap: 4px; font-size: 12px; line-height: 1.35; color: var(--text-2); }
  .note strong { color: var(--text); font-weight: 600; }
  .note.alone { grid-column: 1 / -1; aspect-ratio: auto; min-height: 72px; }
  .spinner { width: 16px; height: 16px; border-radius: 50%; border: 2px solid #ffffff30; border-top-color: #fff; animation: spin 0.8s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
  .foot { display: flex; align-items: flex-start; justify-content: space-between; gap: 12px; }
</style>
