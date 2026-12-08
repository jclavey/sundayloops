<script lang="ts">
  // A labelled slider with its value (LabeledSlider). `input` fires while
  // dragging; `change` when it's let go (to end the undo step).
  let { label, value, min, max, step = "any", text, disabled = false, input, change, id }: {
    label: string; value: number; min: number; max: number; step?: number | "any"; text: string; disabled?: boolean;
    input: (v: number) => void; change?: () => void; id?: string;
  } = $props();
  const fill = $derived(`${(100 * (value - min)) / (max - min || 1)}%`);
</script>

<div class="slider" class:disabled>
  <div class="top"><label for={id}>{label}</label><span class="value tabular">{text}</span></div>
  <input {id} type="range" {min} {max} {step} {value} {disabled} style:--fill={fill} aria-label={label}
    oninput={(e) => input(+e.currentTarget.value)} onchange={() => change?.()} />
</div>

<style>
  .slider { display: flex; flex-direction: column; gap: 1px; }
  .top { display: flex; justify-content: space-between; gap: 0.5rem; }
  .value { color: var(--text-2); }
  input { width: 100%; }
  .disabled label { opacity: 0.5; }
</style>
