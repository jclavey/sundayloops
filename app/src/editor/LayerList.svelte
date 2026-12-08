<script lang="ts">
  // The layer list, top of the stack first; the background is always last
  // and can't move. Drag a row to reorder; right-click for its commands.
  import { overLayerLimit, softLayerLimit } from "../core/project";
  import { isAdjusted, speedChange } from "../core/solver";
  import ContextMenu from "../ui/ContextMenu.svelte";
  import Icon from "../ui/Icon.svelte";
  import Menu from "../ui/Menu.svelte";
  import type { AppState } from "./app.svelte";
  import { addEntries, layerEntries } from "./layerMenus";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
  const layers = $derived(editor.project.layers);
  /** Top first. */
  const rows = $derived([...layers].reverse());
  const selectedIndex = $derived(layers.findIndex((l) => l.id === editor.selected));

  // Dragging a row: pointer events (the window blocks the browser's own drag and drop).
  let list: HTMLElement;
  let drag = $state<{ id: string; startY: number; moved: boolean; gap: number } | null>(null);

  function pointerdown(e: PointerEvent, id: string, isBg: boolean) {
    if (e.button !== 0 || (e.target as Element).closest("button")) return;
    editor.selected = id;
    if (isBg) return;
    drag = { id, startY: e.clientY, moved: false, gap: -1 };
    (e.currentTarget as Element).setPointerCapture(e.pointerId);
  }

  /** The stack index a drop at `y` would put the layer at (1 or more). */
  function gapAt(y: number): number {
    const els = [...list.querySelectorAll<HTMLElement>("[data-row]")];
    // Rows are top first: row k (from the top) is stack index layers.length - 1 - k.
    let k = els.length - 1;   // below every overlay: just above the background
    for (let j = 0; j < els.length - 1; j++) {
      const r = els[j].getBoundingClientRect();
      if (y < r.top + r.height / 2) { k = j; break; }
    }
    return layers.length - k;
  }

  function pointermove(e: PointerEvent) {
    if (!drag) return;
    if (!drag.moved && Math.abs(e.clientY - drag.startY) < 4) return;
    drag = { ...drag, moved: true, gap: gapAt(e.clientY) };
  }

  function pointerup() {
    if (drag?.moved && drag.gap > 0) {
      const from = layers.findIndex((l) => l.id === drag!.id);
      // Gap g is between stack indices g - 1 and g; taking the layer out first shifts gaps above it down.
      const to = drag.gap > from ? drag.gap - 1 : drag.gap;
      editor.moveTo(drag.id, Math.max(1, Math.min(to, layers.length - 1)));
    }
    drag = null;
  }

  /** The row (top first) the insertion line is drawn above, while dragging. */
  const line = $derived(drag?.moved ? layers.length - drag.gap : -1);

  // Keep the selected row in view (a new layer is selected, and added at the top).
  $effect(() => {
    const id = editor.selected; void layers.length;
    queueMicrotask(() => list?.querySelector(`[data-id="${id}"]`)?.scrollIntoView({ block: "nearest" }));
  });
</script>

<div class="panel">
  <div class="head">Layers</div>
  <div class="list" bind:this={list} role="listbox" aria-label="Layers" tabindex="-1">
    {#each rows as l, k (l.id)}
      {@const isBg = l.id === layers[0].id}
      {@const adjusted = isAdjusted(editor.plan, l.id)}
      {@const selected = editor.selected === l.id}
      <ContextMenu entries={() => layerEntries(app, l.id)} onopen={() => (editor.selected = l.id)}>
        <div class="row" class:selected class:hidden={!l.isVisible} class:dragging={drag?.moved && drag.id === l.id}
          class:line-above={line === k}
          data-row="" data-id={l.id} role="option" aria-selected={selected} tabindex="-1"
          onpointerdown={(e) => pointerdown(e, l.id, isBg)} onpointermove={pointermove} onpointerup={pointerup} onpointercancel={() => (drag = null)}>
          <button class="icon-btn eye" class:on={l.isVisible} title={l.isVisible ? "Hide" : "Show"}
            onclick={() => editor.toggleVisible(l.id)}><Icon name={l.isVisible ? "eye" : "eye-off"} /></button>
          <div class="text">
            <div class="name">{l.name}</div>
            <div class="sub">{isBg ? `Background · ${l.content.type.name}` : l.content.type.name}</div>
            {#if adjusted}
              {@const pc = speedChange(editor.plan, l.id) * 100}
              <div class="sub adjusted">Speed {pc > 0 ? "+" : ""}{pc.toFixed(0)}% to fit the loop</div>
            {/if}
          </div>
          <button class="icon-btn lock" class:on={l.isLocked} title={l.isLocked ? "Unlock" : "Lock: no edits, and Randomise leaves it alone"}
            onclick={() => editor.toggleLocked(l.id)}><Icon name={l.isLocked ? "lock" : "unlock"} size={14} /></button>
        </div>
      </ContextMenu>
    {/each}
  </div>
  {#if overLayerLimit(editor.project)}
    <p class="caption warn-text limit">More than {softLayerLimit} layers: the preview may stutter. Export is unaffected.</p>
  {/if}
  <div class="foot">
    <Menu entries={() => addEntries(app)} class="btn small add" title="Add a layer above the selected one" side="top">
      <Icon name="plus" size={13} /> Add
    </Menu>
    <span class="spacer"></span>
    <button class="icon-btn" title="Duplicate layer" disabled={selectedIndex <= 0} onclick={() => editor.duplicate()}><Icon name="duplicate" /></button>
    <button class="icon-btn" title="Delete layer" disabled={selectedIndex <= 0} onclick={() => editor.remove()}><Icon name="trash" /></button>
  </div>
</div>

<style>
  .panel { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  .head { padding: 12px 12px 6px; font-size: 11.5px; font-weight: 600; color: var(--text-3); }
  .list { flex: 1; min-height: 0; overflow-y: auto; padding: 0 6px 6px; display: flex; flex-direction: column; gap: 1px; }
  .row { display: flex; align-items: center; gap: 6px; padding: 5px 4px 5px 4px; border-radius: 6px; position: relative; }
  .row:hover:not(.selected) { background: #ffffff08; }
  .row.selected { background: var(--select); }
  .row.hidden .text { opacity: 0.55; }
  .row.dragging { opacity: 0.5; }
  .row.line-above::before { content: ""; position: absolute; left: 4px; right: 4px; top: -1.5px; height: 2px; border-radius: 1px; background: var(--blue); }
  .text { flex: 1; min-width: 0; }
  .name { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sub { font-size: 11.5px; color: var(--text-3); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .selected .sub { color: #c9d6e3; }
  .adjusted { color: var(--warn); }
  .selected .adjusted { color: var(--light-gold); }
  .eye.on { color: var(--blue); }
  .selected .eye.on { color: #fff; }
  .lock { color: #ffffff40; }
  .lock.on { color: var(--light-gold); }
  .limit { margin: 0 12px 6px; }
  .foot { display: flex; align-items: center; gap: 4px; padding: 8px 10px; border-top: 1px solid var(--line-soft); }
  .spacer { flex: 1; }
</style>
