<script lang="ts">
  // Over the preview, for a layer with a position (positions.ts): hovering
  // shows a faint crosshair through it, across the whole preview, and dragging
  // moves it by as much as the pointer moves, wherever the drag starts (one
  // undo step). With two (Glow's start and end), the one nearer the pointer
  // is the one that moves, and its crosshair is blue. Never exported. Locked
  // layers can't move.
  import type { AppState } from "./app.svelte";
  import { frameIn, positions, type Position } from "./positions";

  let { app, width, height }: { app: AppState; width: number; height: number } = $props();
  const editor = $derived(app.editor);
  const layer = $derived(editor.layer);
  const points = $derived(layer && !layer.isLocked ? positions(layer) : []);
  const frame = $derived(frameIn(width, height));

  let hover = $state(false);
  /** The position nearer the pointer, which a drag would move. */
  let nearest = $state(0);
  let drag = $state<{ index: number; dx: number; dy: number; startX: number; startY: number; moved: boolean } | null>(null);

  const value = (spec: Position["x"]) => (layer!.content.params[spec.id] as number);
  /** A position in view pixels. */
  const at = (p: Position) => ({ left: frame.left + value(p.x) * frame.w, top: frame.top + (1 - value(p.y)) * frame.h });
  const local = (e: PointerEvent) => { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };

  function nearestTo(m: { x: number; y: number }) {
    let index = 0, best = Infinity;
    points.forEach((p, i) => { const q = at(p); const d = Math.hypot(q.left - m.x, q.top - m.y); if (d < best) { best = d; index = i; } });
    return index;
  }

  function pointerdown(e: PointerEvent) {
    if (e.button !== 0 || !points.length) return;
    const m = local(e);
    const index = nearestTo(m);
    // The offset is kept, so the position moves by as much as the pointer, without jumping to it.
    const q = at(points[index]);
    drag = { index, dx: q.left - m.x, dy: q.top - m.y, startX: m.x, startY: m.y, moved: false };
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    editor.endEdit();
  }

  function pointermove(e: PointerEvent) {
    if (!drag) { if (points.length > 1) nearest = nearestTo(local(e)); return; }
    if (!layer) return;
    const m = local(e);
    if (!drag.moved && Math.hypot(m.x - drag.startX, m.y - drag.startY) < 3) return;
    drag.moved = true;
    const p = points[drag.index];
    const x = (m.x + drag.dx - frame.left) / frame.w, y = 1 - (m.y + drag.dy - frame.top) / frame.h;
    // Both in one undo step, merged while dragging (the setting clamps to its range).
    editor.setSetting(layer.id, p.x.id, x, `Move ${layer.name}`);
    editor.setSetting(layer.id, p.y.id, y, `Move ${layer.name}`);
  }

  function pointerup() {
    if (drag?.moved) editor.endEdit();
    drag = null;
  }
</script>

{#if layer && points.length}
  <!-- svelte-ignore a11y_no_static_element_interactions (a pointer shortcut: the same settings are under More… in the inspector) -->
  <div class="overlay" class:dragging={drag?.moved}
    onpointerenter={() => (hover = true)} onpointerleave={() => (hover = false)}
    onpointerdown={pointerdown} onpointermove={pointermove} onpointerup={pointerup} onpointercancel={() => { editor.endEdit(); drag = null; }}>
    {#if hover || drag}
      {#each points as p, i (p.x.id)}
        {@const q = at(p)}
        <div class="cross" class:active={drag?.index === i} class:chosen={points.length > 1 && (drag ? drag.index : nearest) === i}>
          <!-- Across the whole preview area, bars above and below the frame included. -->
          <span class="h" style:top={`${q.top}px`} style:left="0" style:width={`${width}px`}></span>
          <span class="v" style:left={`${q.left}px`} style:top="0" style:height={`${height}px`}></span>
          <span class="dot" style:left={`${q.left}px`} style:top={`${q.top}px`}></span>
        </div>
      {/each}
    {/if}
  </div>
{/if}

<style>
  .overlay { position: absolute; inset: 0; cursor: crosshair; z-index: 5; }
  .overlay.dragging { cursor: grabbing; }
  .cross span { position: absolute; pointer-events: none; background: #ffffff40; box-shadow: 0 0 0 0.5px #0004; }
  .h { height: 1px; transform: translateY(-0.5px); }
  .v { width: 1px; transform: translateX(-0.5px); }
  .dot { width: 9px; height: 9px; border-radius: 50%; transform: translate(-50%, -50%); background: none !important; box-shadow: 0 0 0 1.5px #ffffffa0, 0 0 3px #000a !important; }
  .cross.active span { background: #ffffff80; }
  .cross.active .dot { box-shadow: 0 0 0 2px #fff, 0 0 3px #000a !important; }
  /* Of two, the one a drag moves. */
  .cross.chosen span { background: color-mix(in srgb, var(--blue) 75%, transparent); }
  .cross.chosen .dot { box-shadow: 0 0 0 2px var(--blue), 0 0 3px #000a !important; }
</style>
