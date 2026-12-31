<script lang="ts">
  // The left panel: the whole design (the project's own settings), then the
  // layers, top of the stack first, then the background on its own (there's
  // always one, and it can't move). Drag a row to reorder (by its grip, on a
  // touch screen); right-click or long-press it for its commands.
  // Keyboard: the selected row is the list's one Tab stop; ↑ ↓ (Home, End)
  // select, ⌘↑ ⌘↓ (Ctrl on Windows) move the layer, Delete removes it.
  // A row is also selected by a click or Enter or Space, as VoiceOver and
  // other screen readers press it (design critique F6), not only by a pointer
  // going down, which is also what starts a drag.
  import { tick } from "svelte";
  import { imageNeeded, shownImages } from "../core/content";
  import { canMove } from "../core/project";
  import { isAdjusted, speedChange } from "../core/solver";
  import ContextMenu from "../ui/ContextMenu.svelte";
  import Icon from "../ui/Icon.svelte";
  import { shortcut } from "../ui/menu";
  import { Popover } from "bits-ui";
  import type { Layer } from "../core/project";
  import type { AppState } from "./app.svelte";
  import AddGallery from "./AddGallery.svelte";
  import { layerEntries } from "./layerMenus";
  import { touchInterface } from "../shell/platform";

  /** `narrowable`: the iPad, where the list can be narrow (names only, wrapping; hiding, locking, duplicating,
   *  deleting and moving are in each row's long-press menu), widened with a button at its foot. */
  let { app, narrowable = false }: { app: AppState; narrowable?: boolean } = $props();
  const narrow = $derived(narrowable && app.layerListNarrow);
  let addOpen = $state(false);
  const editor = $derived(app.editor);
  const layers = $derived(editor.project.layers);
  /** Top first. */
  const rows = $derived([...layers].reverse());
  const selectedIndex = $derived(layers.findIndex((l) => l.id === editor.selected));

  // Dragging a row: pointer events (the window blocks the browser's own drag and drop).
  // On a touch screen only by the row's grip, so a finger on the rest of the row can
  // scroll the list, or long-press for the row's menu.
  const touch = touchInterface();
  let list: HTMLElement;
  let drag = $state<{ id: string; startY: number; moved: boolean; gap: number } | null>(null);

  function pointerdown(e: PointerEvent, id: string, isBg: boolean) {
    if (e.button !== 0 || (e.target as Element).closest("button")) return;
    editor.selected = id;
    if (isBg || (e.pointerType === "touch" && !(e.target as Element).closest(".grip"))) return;
    drag = { id, startY: e.clientY, moved: false, gap: -1 };
    (e.currentTarget as Element).setPointerCapture(e.pointerId);
  }

  /** The stack index a drop at `y` would put the layer at (1 or more). */
  function gapAt(y: number): number {
    const els = [...list.querySelectorAll<HTMLElement>("[data-row]")];
    // Rows are top first: row k (from the top) is stack index layers.length - 1 - k.
    // The background is in its own section below, not among them.
    let k = els.length;   // below every overlay: just above the background
    for (let j = 0; j < els.length; j++) {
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

  // MARK: Keyboard

  let panel: HTMLElement;
  /** Every row's id in the order shown: Whole design (""), the layers top first, the background. */
  const order = $derived(["", ...rows.map((l) => l.id)]);

  async function focusRow(id: string) {
    await tick();
    panel?.querySelector<HTMLElement>(`[data-id="${CSS.escape(id)}"]`)?.focus();
  }

  /** Selects a row pressed without a pointer (a click from a screen reader, or the press after a pointer's). */
  function press(e: MouseEvent, id: string) {
    if ((e.target as Element).closest("button")) return;
    editor.selected = id;
  }

  function keydown(e: KeyboardEvent) {
    const target = (e.target as Element).closest?.<HTMLElement>("[data-id]");
    if (!target) return;
    // Enter or Space selects the row it's on (not on the row's eye or lock, which they press).
    if ((e.key === "Enter" || e.key === " ") && !e.metaKey && !e.ctrlKey && !e.altKey) {
      if ((e.target as Element).closest("button")) return;
      e.preventDefault();
      editor.selected = target.dataset.id ?? "";
      return;
    }
    // H hides or shows, L locks or unlocks, the focused layer (the eye and lock aren't Tab stops; critique F21).
    const rowId = target.dataset.id;
    if (rowId && !e.metaKey && !e.ctrlKey && !e.altKey && (e.key === "h" || e.key === "H" || e.key === "l" || e.key === "L")) {
      e.preventDefault();
      if (e.key.toLowerCase() === "h") editor.toggleVisible(rowId); else editor.toggleLocked(rowId);
      return;
    }
    const i = order.indexOf(editor.selected);
    const mod = e.metaKey || e.ctrlKey;
    let next: number | undefined;
    if (mod && (e.key === "ArrowUp" || e.key === "ArrowDown")) {
      e.preventDefault();
      const delta = e.key === "ArrowUp" ? 1 : -1;
      if (canMove(editor.project, editor.selected, delta)) { editor.move(editor.selected, delta); void focusRow(editor.selected); }
      return;
    }
    if (e.altKey || mod) return;
    if (e.key === "ArrowUp") next = Math.max(0, i - 1);
    else if (e.key === "ArrowDown") next = Math.min(order.length - 1, i + 1);
    else if (e.key === "Home") next = 0;
    else if (e.key === "End") next = order.length - 1;
    if (next === undefined) return;
    e.preventDefault();
    editor.selected = order[next];
    void focusRow(order[next]);
  }

  /** The row (top first) the insertion line is drawn above, while dragging. */
  const line = $derived(drag?.moved ? layers.length - drag.gap : -1);

  // Keep the selected row in view (a new layer is selected, and added at the top).
  $effect(() => {
    const id = editor.selected; void layers.length;
    queueMicrotask(() => list?.querySelector(`[data-id="${id}"]`)?.scrollIntoView({ block: "nearest" }));
  });
</script>

{#snippet row(l: Layer, k: number)}
  {@const isBg = l.id === layers[0].id}
  {@const adjusted = isAdjusted(editor.plan, l.id)}
  {@const needsImage = imageNeeded(l.content) !== undefined}
  {@const imageMissing = !needsImage && editor.assetsListed && shownImages(l.content).some((n) => !editor.assetNames.includes(n))}
  {@const selected = editor.selected === l.id}
  <ContextMenu entries={() => layerEntries(app, l.id)} onopen={() => (editor.selected = l.id)}>
    <!-- svelte-ignore a11y_click_events_have_key_events (Enter and Space are handled by the panel's keydown) -->
    <div class="row" class:selected class:hidden={!l.isVisible} class:dragging={drag?.moved && drag.id === l.id}
      class:line-above={line === k && !isBg} class:line-below={isBg ? false : line === rows.length - 1 && k === rows.length - 2}
      data-row={isBg ? undefined : ""} data-id={l.id} role="option" aria-selected={selected} tabindex={selected ? 0 : -1} aria-keyshortcuts="H L"
      onpointerdown={(e) => pointerdown(e, l.id, isBg)} onclick={(e) => press(e, l.id)} onpointermove={pointermove} onpointerup={pointerup} onpointercancel={() => (drag = null)}>
      <button class="icon-btn eye" tabindex="-1" class:on={l.isVisible} title={`${l.isVisible ? "Hide" : "Show"} (${shortcut("Mod+Shift+H")}, or H)`}
        aria-label={l.isVisible ? `Hide ${l.name}` : `Show ${l.name}`}
        onclick={() => editor.toggleVisible(l.id)}><Icon name={l.isVisible ? "eye" : "eye-off"} /></button>
      <div class="text">
        <div class="name">{#if narrow && l.isLocked}<span class="lock-mark" title="Locked"><Icon name="lock" size={11} /></span>{/if}{l.name}</div>
        <!-- The type, unless the name already says it ("Snow", not "Snow / Snow"). -->
        {#if l.name.trim() !== l.content.type.name}<div class="sub">{l.content.type.name}</div>{/if}
        {#if needsImage}
          <div class="sub warn" title="This layer isn't drawn until it has an image. Choose one in its settings, on the right.">Choose an image</div>
        {:else if imageMissing}
          <div class="sub warn" title="Its image isn't in this project's assets, so the layer isn't drawn. Choose another in its settings, on the right.">Image missing</div>
        {/if}
        {#if adjusted}
          {@const pc = speedChange(editor.plan, l.id) * 100}
          <div class="sub adjusted">Speed {pc > 0 ? "+" : ""}{pc.toFixed(0)}% to fit the loop</div>
        {/if}
      </div>
      <button class="icon-btn lock" tabindex="-1" class:on={l.isLocked}
        title={`${l.isLocked ? "Unlock" : "Lock: no edits, and Randomise leaves it alone"} (${shortcut("Mod+L")}, or L)`}
        aria-label={l.isLocked ? `Unlock ${l.name}` : `Lock ${l.name}`}
        onclick={() => editor.toggleLocked(l.id)}><Icon name={l.isLocked ? "lock" : "unlock"} size={14} /></button>
      {#if touch && !isBg}<span class="grip" data-no-press aria-hidden="true"><Icon name="grip" /></span>{/if}
    </div>
  </ContextMenu>
{/snippet}

<!-- svelte-ignore a11y_no_static_element_interactions (the keys are the rows', which are focusable) -->
<div class="panel" class:narrow bind:this={panel} onkeydown={keydown}>
  <div class="design">
    <!-- svelte-ignore a11y_click_events_have_key_events (Enter and Space are handled by the panel's keydown) -->
    <div class="row" class:selected={editor.selected === ""} data-id="" role="button" aria-pressed={editor.selected === ""} tabindex={editor.selected === "" ? 0 : -1}
      onpointerdown={(e) => { if (e.button === 0) editor.selected = ""; }} onclick={(e) => press(e, "")}>
      <span class="design-icon"><Icon name="image" /></span>
      <div class="text">
        <div class="name">Whole design</div>
        <div class="sub">Palette, motion, adjustments</div>
      </div>
    </div>
  </div>
  <div class="list" bind:this={list} role="listbox" aria-label="Layers" tabindex="-1">
    <div class="head" role="presentation">Layers</div>
    {#each rows.slice(0, -1) as l, k (l.id)}
      {@render row(l, k)}
    {:else}
      <p class="caption empty">Add effects, particles or images over the background with Add, below.</p>
    {/each}
  </div>
  <div class="foot">
    <Popover.Root bind:open={addOpen}>
      <Popover.Trigger class="btn small add" title="Add a layer on top">
        <Icon name="plus" size={13} /><span class="add-label">Add</span>
      </Popover.Trigger>
      <Popover.Portal>
        <Popover.Content class="popover" side="top" align="start" sideOffset={6} collisionPadding={10}>
          <AddGallery {app} mode="add" onpicked={() => (addOpen = false)} />
        </Popover.Content>
      </Popover.Portal>
    </Popover.Root>
    <span class="spacer"></span>
    <button class="icon-btn edit" title="Duplicate layer" disabled={selectedIndex <= 0} onclick={() => editor.duplicate()}><Icon name="duplicate" /></button>
    <button class="icon-btn edit" title="Delete layer" disabled={selectedIndex <= 0} onclick={() => editor.remove()}><Icon name="trash" /></button>
    {#if narrowable}
      <button class="icon-btn widen" class:wide={!narrow} aria-pressed={!narrow} title={narrow ? "Widen the layer list: types and locks" : "Narrow the layer list: names only"}
        aria-label={narrow ? "Widen the layer list" : "Narrow the layer list"} onclick={() => (app.layerListNarrow = !app.layerListNarrow)}><Icon name="chevron" /></button>
    {/if}
  </div>
  <div class="background">
    <div class="head">Background</div>
    {@render row(layers[0], rows.length - 1)}
  </div>
</div>

<style>
  .panel { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  /* Whole design at the top, the layers between (scrolling), the background at the bottom. */
  .design { padding: 10px 8px; border-bottom: 1px solid var(--line-soft); }
  .head { padding: 12px 4px 6px; font-size: 12px; font-weight: 600; color: var(--text-2); }
  .list { flex: 1; min-height: 0; overflow-y: auto; padding: 0 8px 8px; display: flex; flex-direction: column; gap: 4px; }
  .empty { margin: 0; padding: 2px 4px 4px; }
  .background { padding: 0 8px 10px; border-top: 1px solid var(--line-soft); }
  /* Each row a card, so it stands apart from the pane. */
  .row { display: flex; align-items: center; gap: 6px; padding: 5px 4px; border-radius: 6px; position: relative;
    background: var(--panel-2); box-shadow: inset 0 0 0 1px var(--line); }
  .row:hover:not(.selected) { background: var(--raised); }
  .row.selected { background: var(--select); box-shadow: inset 0 0 0 1px #6f9ac180; }
  /* The blue ring is faint on the selected row's blue (F39). */
  .row.selected:focus-visible { outline-color: #fff; }
  /* Hidden: the name dimmed, the type left readable (critique F39). */
  .row.hidden .name { opacity: 0.55; }
  .row.dragging { opacity: 0.5; }
  .row.line-below::after { content: ""; position: absolute; left: 4px; right: 4px; bottom: -3px; height: 2px; border-radius: 1px; background: var(--blue); }
  .row.line-above::before { content: ""; position: absolute; left: 4px; right: 4px; top: -3px; height: 2px; border-radius: 1px; background: var(--blue); }
  .text { flex: 1; min-width: 0; }
  .name { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sub { font-size: 11.5px; color: var(--text-3); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .selected .sub { color: #c9d6e3; }
  .adjusted, .warn { color: var(--warn); }
  .selected .adjusted, .selected .warn { color: var(--light-gold); }
  .design-icon { width: 24px; height: 24px; display: flex; align-items: center; justify-content: center; color: var(--text-2); flex: none; }
  .selected .design-icon { color: #fff; }
  .eye.on { color: var(--blue); }
  .selected .eye.on { color: #fff; }
  /* Quieter than the eye, but a control: at least 3:1 on the row (F38). */
  .lock { color: #ffffff73; }
  .selected .lock { color: #ffffff99; }
  .lock.on, .selected .lock.on { color: var(--light-gold); }
  .foot { display: flex; align-items: center; gap: 4px; padding: 8px 10px; border-top: 1px solid var(--line-soft); }
  .spacer { flex: 1; }
  .widen :global(svg) { transition: transform 0.12s; }
  .widen.wide :global(svg) { transform: rotate(180deg); }
  @media (prefers-reduced-motion: reduce) { .widen :global(svg) { transition: none; } }
  /* Narrow (the iPad): names only, on up to two lines; a hidden layer's name dims and a locked one has a
     small lock. Warnings and speed changes stay. Rows drag only when the list is wide (no grip). */
  .narrow .sub:not(.warn):not(.adjusted) { display: none; }
  .narrow .eye, .narrow .lock, .narrow .grip, .narrow .edit, .narrow .add-label { display: none; }
  .narrow .row { padding: 6px 8px; }
  .narrow .name { white-space: normal; overflow-wrap: anywhere; display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; line-height: 1.25; }
  .narrow .design .row { gap: 4px; padding: 6px 4px; }
  .narrow .foot { gap: 2px; padding: 8px 6px; }
  .lock-mark { display: inline-flex; vertical-align: -1px; margin-right: 4px; color: var(--light-gold); }
  /* Touch (app.css): rows at least 44 pt, a finger's height. */
  :global(.touch) .row { min-height: 44px; box-sizing: border-box; font-size: 14px; }
  /* The grip: the only place a finger drags a row from (the rest scrolls the list). */
  .grip { display: flex; align-items: center; justify-content: center; width: 28px; align-self: stretch; margin: -5px -4px -5px -6px;
    color: var(--text-3); touch-action: none; }
  .selected .grip { color: #c9d6e3; }
</style>
