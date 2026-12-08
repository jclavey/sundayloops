<script lang="ts">
  // One setting's control, generated from its declaration.
  import type { ParamSpec } from "../core/declarations";
  import { colors as contentColors, isLinked } from "../core/content";
  import type { Layer } from "../core/project";
  import type { Editor } from "./editor.svelte";
  import { formatValue, stepFor } from "./format";
  import { displayName } from "../files/assets";

  let { editor, layer, spec }: { editor: Editor; layer: Layer; spec: ParamSpec } = $props();

  const value = $derived(layer.content.params[spec.id]);
  const set = (v: number | string | string[] | boolean) => editor.setSetting(layer.id, spec.id, v, spec.label);
  const done = () => editor.endEdit();
  const t = $derived(spec.type);
</script>

<div class="row">
  <label for={`${layer.id}-${spec.id}`}>{spec.label}</label>
  {#if t.kind === "number"}
    <div class="slider">
      <input id={`${layer.id}-${spec.id}`} type="range" min={t.min} max={t.max} step={stepFor(t.format)}
        value={value as number} oninput={(e) => set(+e.currentTarget.value)} onchange={done} />
      <span class="value">{formatValue(t.format, value as number)}</span>
    </div>
  {:else if t.kind === "signedSpeed"}
    {@const v = value as number}
    <div class="stack">
      <select id={`${layer.id}-${spec.id}`} value={v === 0 ? "still" : v > 0 ? "a" : "b"}
        onchange={(e) => { const d = e.currentTarget.value; set(d === "still" ? 0 : (d === "a" ? 1 : -1) * Math.max(Math.abs(v), t.min)); done(); }}>
        <option value="still">Still</option>
        <option value="a">{t.directions[0]}</option>
        <option value="b">{t.directions[1]}</option>
      </select>
      {#if v !== 0}
        <div class="slider">
          <input type="range" min={t.min} max={t.max} step={stepFor(t.format)} value={Math.abs(v)}
            oninput={(e) => set(Math.sign(v) * +e.currentTarget.value)} onchange={done} />
          <span class="value">{formatValue(t.format, Math.abs(v))}</span>
        </div>
      {/if}
    </div>
  {:else if t.kind === "choice"}
    <select id={`${layer.id}-${spec.id}`} value={value as string} onchange={(e) => { set(e.currentTarget.value); done(); }}>
      {#each t.choices as c (c.id)}<option value={c.id}>{c.label}</option>{/each}
    </select>
  {:else if t.kind === "toggle"}
    <input id={`${layer.id}-${spec.id}`} type="checkbox" checked={value as boolean} onchange={(e) => { set(e.currentTarget.checked); done(); }} />
  {:else if t.kind === "image"}
    <select id={`${layer.id}-${spec.id}`} value={value as string} onchange={async (e) => {
        const sel = e.currentTarget, v = sel.value;
        if (v === "__import__") {
          sel.value = value as string;
          const name = await editor.importImage?.();
          if (name) { set(name); done(); }
        } else { set(v); done(); }
      }}>
      <option value="">None</option>
      {#each editor.assetNames as a (a)}<option value={a}>{displayName(a)}</option>{/each}
      {#if value && !editor.assetNames.includes(value as string)}<option value={value as string}>{displayName(value as string)} (missing)</option>{/if}
      {#if editor.importImage}<option value={"__import__"}>Import image…</option>{/if}
    </select>
  {:else if t.kind === "colors"}
    {@const linked = isLinked(layer.content, spec.id)}
    {@const cs = contentColors(layer.content, spec.id, [...editor.project.palette])}
    <div class="stack">
      <label class="check"><input type="checkbox" checked={linked} onchange={(e) => editor.linkColors(layer.id, spec.id, e.currentTarget.checked)} /> Follow palette</label>
      <div class="swatches">
        {#each cs as c, i (i)}
          <input type="color" value={c.toLowerCase()} disabled={linked}
            oninput={(e) => { const next = [...cs]; next[i] = e.currentTarget.value.toUpperCase(); set(next); }} onchange={done} />
        {/each}
        {#if !linked && cs.length < t.max}
          <button class="small" onclick={() => { set([...cs, cs[cs.length - 1]]); done(); }} title="Add a colour">+</button>
        {/if}
        {#if !linked && cs.length > t.min}
          <button class="small" onclick={() => { set(cs.slice(0, -1)); done(); }} title="Remove the last colour">−</button>
        {/if}
      </div>
    </div>
  {/if}
</div>

<style>
  .row { display: grid; grid-template-columns: 6.5rem minmax(0, 1fr); align-items: center; gap: 0.5rem; margin: 0.3rem 0; }
  label { color: #aaa; }
  .slider { display: flex; align-items: center; gap: 0.5rem; }
  .slider input { flex: 1; min-width: 0; }
  .value { flex: none; width: 3.8rem; text-align: right; font-variant-numeric: tabular-nums; color: #ddd; }
  .stack { display: flex; flex-direction: column; gap: 0.3rem; }
  .swatches { display: flex; gap: 0.3rem; align-items: center; flex-wrap: wrap; }
  input[type="color"] { width: 2.2rem; height: 1.6rem; padding: 0; border: 1px solid #444; background: none; }
  .check { display: flex; gap: 0.3rem; align-items: center; }
  .small { width: 1.6rem; height: 1.6rem; padding: 0; }
</style>
