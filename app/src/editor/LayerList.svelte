<script lang="ts">
  // The layer list, top of the stack first, the background last; the
  // project's own settings above. Reordering by buttons (and the Layer menu)
  // for now: drag to reorder is a later step.
  import { canBeOverlay, layerTypes } from "../core/declarations";
  import { canMove } from "../core/project";
  import { renderableTypes } from "../render/renderer";
  import type { Editor } from "./editor.svelte";

  let { editor }: { editor: Editor } = $props();
  const rows = $derived([...editor.project.layers].reverse());
  const addable = layerTypes.filter((t) => canBeOverlay(t) && renderableTypes.has(t.id));
</script>

<div class="list">
  <button class="row project" class:selected={editor.selected === "project"} onclick={() => (editor.selected = "project")}>
    {editor.project.name || "Untitled"}
  </button>
  {#each rows as l (l.id)}
    {@const isBg = l.id === editor.project.layers[0].id}
    <div class="row" class:selected={editor.selected === l.id} role="button" tabindex="0"
      onclick={() => (editor.selected = l.id)} onkeydown={(e) => e.key === "Enter" && (editor.selected = l.id)}>
      <input type="checkbox" checked={l.isVisible} title="Show or hide"
        onclick={(e) => e.stopPropagation()}
        onchange={(e) => { editor.setLayer(l.id, { isVisible: e.currentTarget.checked }, l.isVisible ? "Hide Layer" : "Show Layer"); editor.endEdit(); }} />
      <span class="name" class:dim={!l.isVisible}>{l.name}</span>
      {#if !isBg}
        <span class="buttons">
          <button disabled={!canMove(editor.project, l.id, 1)} onclick={(e) => { e.stopPropagation(); editor.move(l.id, 1); }} title="Move up">▲</button>
          <button disabled={!canMove(editor.project, l.id, -1)} onclick={(e) => { e.stopPropagation(); editor.move(l.id, -1); }} title="Move down">▼</button>
        </span>
      {:else}
        <span class="tag">background</span>
      {/if}
    </div>
  {/each}
</div>
<div class="actions">
  <select value="" onchange={(e) => { editor.add(e.currentTarget.value); e.currentTarget.value = ""; }}>
    <option value="" disabled>Add layer…</option>
    {#each addable as t (t.id)}<option value={t.id}>{t.name}</option>{/each}
  </select>
  <button disabled={editor.selected === "project" || editor.selected === editor.project.layers[0].id} onclick={() => editor.remove()}>Remove</button>
</div>

<style>
  .list { display: flex; flex-direction: column; gap: 2px; }
  .row { display: flex; align-items: center; gap: 0.4rem; padding: 0.35rem 0.5rem; border-radius: 5px; background: #1c1c1c;
    color: #ddd; text-align: left; border: none; font: inherit; cursor: default; }
  .row.selected { background: #2d4a7a; }
  .project { font-weight: 600; margin-bottom: 0.4rem; }
  .name { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .dim { opacity: 0.5; }
  .tag { font-size: 0.75em; color: #888; }
  .buttons button { padding: 0 0.3rem; font-size: 0.7em; }
  .actions { display: flex; gap: 0.4rem; margin-top: 0.6rem; }
  .actions select { flex: 1; }
</style>
