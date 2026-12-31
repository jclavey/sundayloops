<script lang="ts">
  // The loop, as one chip under the preview: "20 s loop · 63 MB", what the
  // export will be. Its popover has the settings (LoopLengthControls): the
  // length the loop solver aims for, a most it may be, or locked at a length;
  // and which layers' speeds were changed to fit, in words. (The layer list
  // marks those layers too, so the chip doesn't.)
  import { Popover } from "bits-ui";
  import { estimatedBytes } from "../core/project";
  import { isAdjusted, maxDurationLimit, minDuration, speedChange, varietyLabel, varietyRange } from "../core/solver";
  import type { Variety } from "../core/project";
  import Icon from "../ui/Icon.svelte";
  import Switch from "../ui/Switch.svelte";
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
  /** The offered maximums, plus the project's own if it's another value (set by the assistant, say). */
  const maxChoices = $derived([...new Set([10, 15, 20, 30, 45, ...(loop.maxDuration !== undefined ? [loop.maxDuration] : [])])].sort((a, b) => a - b));
  const setLocked = (d: number) => editor.setLoop({ lockedDuration: Math.min(Math.max(Math.round(d * 2) / 2, minDuration), maxDurationLimit) }, "Loop Length");
  /** Whole seconds when it is one (20 s), else one decimal (17.5 s). */
  const secs = (d: number) => (Math.abs(d - Math.round(d)) < 0.05 ? d.toFixed(0) : d.toFixed(1));
  const size = $derived(sizeText(estimatedBytes(editor.project.export, plan.duration)).replace(/^about /, ""));
</script>

<Popover.Root>
  <Popover.Trigger class="chip loop-chip tabular" title="The loop's length and the export's size. Click to change how long the loop is.">
    {secs(plan.duration)} s loop · {size}<Icon name="chevron-down" size={11} />
  </Popover.Trigger>
  <Popover.Portal>
    <Popover.Content class="popover" side="top" align="end" sideOffset={8} collisionPadding={10}>
      <div class="loop">
        <h3>Loop length</h3>
        <p class="caption">SundayLoops picks a length that every layer's motion fits into seamlessly.</p>
        {#if locked}
          <div class="row">
            <span>Length</span>
            <div class="stepper">
              <button class="icon-btn" title="Shorter" disabled={loop.lockedDuration! <= minDuration} onclick={() => { setLocked(loop.lockedDuration! - 0.5); editor.endEdit(); }}><Icon name="minus" size={12} /></button>
              <span class="value tabular">{loop.lockedDuration!.toFixed(1)} s</span>
              <button class="icon-btn" title="Longer" disabled={loop.lockedDuration! >= maxDurationLimit} onclick={() => { setLocked(loop.lockedDuration! + 0.5); editor.endEdit(); }}><Icon name="plus" size={12} /></button>
            </div>
          </div>
        {:else}
          <div class="row">
            <label for="loop-length">Length</label>
            <select id="loop-length" title="The app picks a length near this that fits every layer's speed" value={loop.variety}
              onchange={(e) => { editor.endEdit(); editor.setLoop({ variety: e.currentTarget.value as Variety }, "Loop Length"); editor.endEdit(); }}>
              {#each ["shorter", "balanced", "longer"] as const as v (v)}<option value={v}>{varietyLabel(v)}</option>{/each}
            </select>
          </div>
          <div class="row">
            <label for="loop-max">Keep under</label>
            <select id="loop-max" title="Keeps the loop at or under this length (smaller files); speeds are adjusted to fit if needed"
              value={loop.maxDuration === undefined ? "" : String(loop.maxDuration)}
              onchange={(e) => { const v = e.currentTarget.value; editor.endEdit(); editor.setLoop({ maxDuration: v ? +v : undefined }, "Maximum Length"); editor.endEdit(); }}>
              <option value="">No limit</option>
              {#each maxChoices as m (m)}<option value={String(m)}>{m} s</option>{/each}
            </select>
          </div>
        {/if}
        <div class="row">
          <span>{locked ? "Locked" : `Lock at ${secs(plan.duration)} s`}</span>
          <Switch label="Lock the loop length" title={locked ? "Unlock: the app picks the length again" : "Keep this length while editing"}
            checked={locked} change={(on) => editor.setLengthLocked(on)} />
        </div>
        {#if outside}
          <p class="caption">No length from {range[0].toFixed(0)} to {range[1].toFixed(0)} s fits every layer's speed, so the loop is longer. Speed up the slow layers, or lock the length.</p>
        {/if}
        {#if adjusted.length}
          <div class="adjusted">
            <h4><Icon name="warning" size={13} /> Speeds changed to fit</h4>
            <ul>{#each adjusted as l (l.id)}<li>{l.name} {change(l.id)}</li>{/each}</ul>
          </div>
        {/if}
        <p class="caption">{secs(plan.duration)} s at {editor.project.export.fps} fps: {sizeText(estimatedBytes(editor.project.export, plan.duration))}.</p>
      </div>
    </Popover.Content>
  </Popover.Portal>
</Popover.Root>

<style>
  /* As the readability chip beside it. */
  :global(.loop-chip) { display: inline-flex; align-items: center; gap: 5px; height: 26px; padding: 0 10px; border-radius: 13px; white-space: nowrap;
    border: 1px solid var(--line); background: none; color: var(--text-2); font: inherit; font-size: 12px; }
  :global(.loop-chip:hover) { background: #ffffff0a; color: var(--text); }
  .loop { width: 260px; display: flex; flex-direction: column; gap: 10px; }
  h3 { margin: 0; font-size: 12px; font-weight: 600; color: var(--text-2); }
  .row { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
  .row select { width: 130px; }
  .stepper { display: flex; align-items: center; gap: 2px; background: var(--raised); border-radius: var(--radius); }
  .value { min-width: 48px; text-align: center; }
  .adjusted { display: flex; flex-direction: column; gap: 4px; padding-top: 8px; border-top: 1px solid #ffffff14; }
  h4 { margin: 0; display: flex; align-items: center; gap: 5px; font-size: 12px; font-weight: 600; color: var(--warn); }
  ul { margin: 0; padding-left: 18px; color: var(--text-2); }
  p { margin: 0; }
  /* Touch (app.css): finger-sized. */
  :global(.touch .loop-chip) { height: 36px; padding: 0 14px; border-radius: 18px; }
</style>
