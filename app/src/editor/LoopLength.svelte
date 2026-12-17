<script lang="ts">
  // Loop length: chosen by the loop solver from the variety and the layers'
  // speeds, or locked (LoopLengthControls). With the size, it's what the export will be.
  import { estimatedBytes } from "../core/project";
  import { isAdjusted, maxDurationLimit, minDuration, speedChange, varietyLabel, varietyRange } from "../core/solver";
  import type { Variety } from "../core/project";
  import Icon from "../ui/Icon.svelte";
  import type { AppState } from "./app.svelte";
  import { sizeText } from "./format";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
  const loop = $derived(editor.project.loop);
  const plan = $derived(editor.plan);
  const locked = $derived(loop.lockedDuration !== undefined);
  const range = $derived(varietyRange(loop.variety));
  const outside = $derived(!locked && loop.maxDuration === undefined && (plan.duration < range[0] - 1e-9 || plan.duration > range[1] + 1e-9));
  const adjusted = $derived(editor.project.layers.filter((l) => isAdjusted(plan, l.id)));
  const change = (id: string) => { const c = speedChange(plan, id); return `${Math.round(Math.abs(c) * 100)}% ${c > 0 ? "faster" : "slower"}`; };
  /** Said in words, not only by the icon: one layer by name, several by count (named in the tooltip). */
  const adjustedText = $derived(adjusted.length === 1 ? `${adjusted[0].name} ${change(adjusted[0].id)}` : `${adjusted.length} speeds changed`);
  /** The offered maximums, plus the project's own if it's another value (set by the assistant, say). */
  const maxChoices = $derived([...new Set([10, 15, 20, 30, 45, ...(loop.maxDuration !== undefined ? [loop.maxDuration] : [])])].sort((a, b) => a - b));
  const setLocked = (d: number) => editor.setLoop({ lockedDuration: Math.min(Math.max(Math.round(d * 2) / 2, minDuration), maxDurationLimit) }, "Loop Length");
</script>

<div class="loop">
  {#if locked}
    <span class="label">Loop length</span>
    <div class="stepper">
      <button class="icon-btn" title="Shorter" disabled={loop.lockedDuration! <= minDuration} onclick={() => { setLocked(loop.lockedDuration! - 0.5); editor.endEdit(); }}><Icon name="minus" size={12} /></button>
      <button class="icon-btn" title="Longer" disabled={loop.lockedDuration! >= maxDurationLimit} onclick={() => { setLocked(loop.lockedDuration! + 0.5); editor.endEdit(); }}><Icon name="plus" size={12} /></button>
    </div>
  {:else}
    <label class="label" for="loop-length">Loop length</label>
    <select id="loop-length" title="The app picks a length near this that fits every layer's speed" value={loop.variety}
      onchange={(e) => { editor.endEdit(); editor.setLoop({ variety: e.currentTarget.value as Variety }, "Loop Length"); editor.endEdit(); }}>
      {#each ["shorter", "balanced", "longer"] as const as v (v)}<option value={v}>{varietyLabel(v)}</option>{/each}
    </select>
    <select aria-label="Longest" title="Keeps the loop at or under this length (smaller files); speeds are adjusted to fit if needed"
      value={loop.maxDuration === undefined ? "" : String(loop.maxDuration)}
      onchange={(e) => { const v = e.currentTarget.value; editor.endEdit(); editor.setLoop({ maxDuration: v ? +v : undefined }, "Maximum Length"); editor.endEdit(); }}>
      <option value="">No limit</option>
      {#each maxChoices as m (m)}<option value={String(m)}>Up to {m} s</option>{/each}
    </select>
  {/if}
  <span class="result tabular" title="The loop's length now, and the export's size at the current settings">{plan.duration.toFixed(1)} s, {sizeText(estimatedBytes(editor.project.export, plan.duration))}</span>
  {#if outside}
    <span class="muted" title={`No length from ${range[0].toFixed(0)} to ${range[1].toFixed(0)} s fits every layer's speed, so the loop is longer. Speed up the slow layers or lock the length.`}>(longer, to fit the speeds)</span>
  {/if}
  {#if adjusted.length}
    <span class="warn-text adjusted" title={`Speed changed by more than 5% to fit the loop: ${adjusted.map((l) => `${l.name} ${change(l.id)}`).join(", ")}`}>
      <Icon name="warning" size={14} /><span class="adjusted-text">{adjustedText}</span></span>
  {/if}
  <button class="btn small" class:on={locked} aria-pressed={locked} title={locked ? "Unlock the loop length" : "Lock the loop length while editing"}
    onclick={() => editor.setLengthLocked(!locked)}><Icon name={locked ? "lock" : "unlock"} size={13} /> Lock</button>
</div>

<style>
  .loop { display: flex; align-items: center; gap: 8px; }
  .stepper { display: flex; gap: 1px; background: var(--raised); border-radius: var(--radius); }
  .label { white-space: nowrap; color: var(--text-2); }
  .result { white-space: nowrap; }
  .adjusted { display: inline-flex; align-items: center; gap: 4px; min-width: 0; white-space: nowrap; }
  .adjusted-text { overflow: hidden; text-overflow: ellipsis; max-width: 180px; }
</style>
