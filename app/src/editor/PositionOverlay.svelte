<script lang="ts">
  // Over the preview, for a layer with a position (positions.ts): hovering
  // shows a faint crosshair through it, across the whole frame, and dragging
  // moves it (one undo step). Grabbed near the crosshair it keeps the offset;
  // elsewhere it jumps to the pointer. Never exported. Locked layers can't move.
  import type { AppState } from "./app.svelte";
  import { frameIn, positions, type Position } from "./positions";

  let { app, width, height }: { app: AppState; width: number; height: number } = $props();
  const editor = $derived(app.editor);
  const layer = $derived(editor.layer);
  const points = $derived(layer && !layer.isLocked ? positions(layer) : []);
  const frame = $derived(frameIn(width, height));

  let hover = $state(false);
  let drag = $state<{ index: number; dx: number; dy: number; startX: number; startY: number; moved: boolean } | null>(null);

  const value = (spec: Position["x"]) => (layer!.content.params[spec.id] as number);
  /** A position in view pixels. */
  const at = (p: Position) => ({ left: frame.left + value(p.x) * frame.w, top: frame.top + (1 - value(p.y)) * frame.h });
  const local = (e: PointerEvent) => { const r = (e.currentTarget as HTMLElement).getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; };

  function pointerdown(e: PointerEvent) {
    if (e.button !== 0 || !points.length) return;
    const m = local(e);
    // The nearest position (Glow has two).
    let index = 0, best = Infinity;
    points.forEach((p, i) => { const q = at(p); const d = Math.hypot(q.left - m.x, q.top - m.y); if (d < best) { best = d; index = i; } });
    const q = at(points[index]);
    const near = best < 24;
    drag = { index, dx: near ? q.left - m.x : 0, dy: near ? q.top - m.y : 0, startX: m.x, startY: m.y, moved: false };
    (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
    editor.endEdit();
  }

  function pointermove(e: PointerEvent) {
    if (!drag || !layer) return;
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
        <div class="cross" class:active={drag?.index === i}>
          <span class="h" style:top={`${q.top}px`} style:left={`${frame.left}px`} style:width={`${frame.w}px`}></span>
          <span class="v" style:left={`${q.left}px`} style:top={`${frame.top}px`} style:height={`${frame.h}px`}></span>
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
</style>
