<script lang="ts">
  // A labelled slider with its value (LabeledSlider). `input` fires while
  // dragging; `change` when it's let go (to end the undo step).
  //
  // Click the value to type one (in the units shown: `parse` reads it, else the
  // first number typed is the value). With `reset`, a reset button shows on
  // hover (always, on touch) when the value isn't the default, and double-clicking the label
  // resets too. A typed value and a reset are each one undo step. On touch the value is typed
  // in a dialog (ui/askText), above the keyboard, rather than in place.
  import { touchInterface } from "../shell/platform";
  import { askText } from "./askText";
  import Icon from "./Icon.svelte";

  let { label, value, min, max, step = "any", text, disabled = false, input, change, id, reset, parse }: {
    label: string; value: number; min: number; max: number; step?: number | "any"; text: string; disabled?: boolean;
    input: (v: number) => void; change?: () => void; id?: string;
    /** The default, to reset to. */
    reset?: number;
    /** A typed value, in the units shown, to the stored value (undefined if it isn't one). */
    parse?: (typed: string) => number | undefined;
  } = $props();
  const fill = $derived(`${(100 * (value - min)) / (max - min || 1)}%`);
  let editing = $state(false);
  const canReset = $derived(reset !== undefined && !disabled && Math.abs(value - reset) > 1e-9);

  /** The first number in what was typed ("70%", "×1.5", "-0.3 stops"). */
  const firstNumber = (s: string) => {
    const m = s.replace(",", ".").replace("−", "-").match(/[-+]?\d*\.?\d+/);
    return m ? +m[0] : undefined;
  };

  /** One undo step of its own. */
  function once(v: number) {
    change?.();
    input(v);
    change?.();
  }

  function commit(typed: string) {
    editing = false;
    const v = (parse ?? firstNumber)(typed);
    if (v === undefined || !Number.isFinite(v)) return;
    let x = Math.min(max, Math.max(min, v));
    if (step !== "any") x = Math.round(x / step) * step;
    if (x !== value) once(x);
  }

  function focusSelect(el: HTMLInputElement) { el.focus(); el.select(); }

  async function typeValue() {
    if (!touchInterface()) { editing = true; return; }
    const typed = await askText({ title: label, value: text, numeric: true, action: "Set" });
    if (typed !== null) commit(typed);
  }
</script>

<div class="slider" class:disabled>
  <div class="top">
    <label for={id} ondblclick={() => canReset && once(reset!)} title={reset !== undefined && !disabled ? "Double-click to reset" : undefined}>{label}</label>
    <span class="right">
      {#if canReset && !editing}
        <button class="reset" title="Reset to the default" aria-label={`Reset ${label}`} onclick={() => once(reset!)}><Icon name="reset" size={11} /></button>
      {/if}
      {#if editing}
        <input class="typed tabular" type="text" value={text} aria-label={label} use:focusSelect
          onkeydown={(e) => { if (e.key === "Enter") commit(e.currentTarget.value); else if (e.key === "Escape") { e.stopPropagation(); editing = false; } }}
          onblur={(e) => editing && commit(e.currentTarget.value)} />
      {:else}
        <button class="value tabular" {disabled} title="Click to type a value" onclick={typeValue}>{text}</button>
      {/if}
    </span>
  </div>
  <input {id} type="range" {min} {max} {step} {value} {disabled} style:--fill={fill} aria-label={label}
    oninput={(e) => input(+e.currentTarget.value)} onchange={() => change?.()} />
</div>

<style>
  .slider { display: flex; flex-direction: column; gap: 1px; }
  .top { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; min-height: 20px; }
  .right { display: flex; align-items: center; gap: 2px; }
  .value { font: inherit; color: var(--text-2); background: none; border: 1px solid transparent; border-radius: 4px; padding: 0 4px; margin-right: -5px; }
  .value:hover:not(:disabled) { border-color: var(--line); color: var(--text); }
  .value:disabled { color: var(--text-3); }
  .typed { width: 72px; height: 20px; padding: 0 4px; margin-right: -5px; text-align: right; font: inherit; }
  .reset { display: none; width: 18px; height: 18px; padding: 0; border: none; border-radius: 4px; background: none; color: var(--text-3);
    align-items: center; justify-content: center; }
  .slider:hover .reset, .reset:focus-visible { display: flex; }
  .reset:hover { color: var(--text); background: #ffffff12; }
  input[type="range"] { width: 100%; }
  .disabled label { opacity: 0.5; }
  /* Touch (app.css): no hover, so reset shows whenever there's something to reset; bigger to tap. */
  :global(.touch) .reset { display: flex; width: 32px; height: 32px; }
  :global(.touch) .top { min-height: 32px; }
  :global(.touch) .value { padding: 6px 8px; margin-right: -9px; font-size: 14px; }
  :global(.touch) .typed { height: 32px; width: 84px; }
</style>
