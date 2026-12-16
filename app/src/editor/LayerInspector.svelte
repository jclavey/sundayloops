<script lang="ts">
  // The selected layer: its name, the layer's own settings (type for the
  // background, opacity and blend for the rest, Shuffle pattern), then its
  // type's settings in their declared groups, each shown only when it applies.
  // Groups named for the loop style ("Motion: wander") are headed just "Motion":
  // the style is for the assistant and the checks; the caption says what it means here.
  import { isVisible } from "../core/content";
  import { blendModes, canBeBackground, groups, layerTypes, type BlendMode } from "../core/declarations";
  import type { Layer } from "../core/project";
  import { isAdjusted, speedChange } from "../core/solver";
  import Icon from "../ui/Icon.svelte";
  import Section from "../ui/Section.svelte";
  import Slider from "../ui/Slider.svelte";
  import type { AppState } from "./app.svelte";
  import ParamControl from "./ParamControl.svelte";

  let { app, layer }: { app: AppState; layer: Layer } = $props();
  const editor = $derived(app.editor);
  const isBackground = $derived(editor.project.layers[0]?.id === layer.id);
  const locked = $derived(layer.isLocked);
  const type = $derived(layer.content.type);
  const speedId = $derived(type.motion.style === "none" ? undefined : type.motion.speed);
  const still = $derived(speedId !== undefined && layer.content.params[speedId] === 0);

  const blendHint = $derived(blendModes.find((b) => b.id === layer.blendMode)?.hint ?? "");
  const heading = (group: string) => group.startsWith("Motion:") ? "Motion" : group;

  async function chooseImage() { return app.doc?.importImage(); }
</script>

<div class="inspector">
  <input class="name" aria-label="Layer name" value={layer.name} disabled={locked}
    oninput={(e) => editor.setLayer(layer.id, { name: e.currentTarget.value }, "Rename Layer")} onchange={() => editor.endEdit()} />
  <div class="caption type">{type.name}</div>
  {#if locked}
    <div class="caption locked"><Icon name="lock" size={12} /> Locked. Unlock it in the layer list to edit.</div>
  {/if}

  <Section title="Layer">
    {#if isBackground}
      <div class="labelled"><label for="bg-type">Type</label>
        <select id="bg-type" disabled={locked} value={type.id} onchange={(e) => editor.setBackgroundType(e.currentTarget.value)}>
          {#each layerTypes.filter(canBeBackground) as t (t.id)}<option value={t.id}>{t.name}</option>{/each}
        </select></div>
    {:else}
      <Slider id="layer-opacity" label="Opacity" value={layer.opacity} min={0} max={1} disabled={locked} text={`${Math.round(layer.opacity * 100)}%`}
        input={(v) => editor.setLayer(layer.id, { opacity: v }, "Opacity")} change={() => editor.endEdit()} />
      <div class="labelled"><label for="layer-blend">Blend</label>
        <select id="layer-blend" disabled={locked} value={layer.blendMode}
          onchange={(e) => { editor.endEdit(); editor.setLayer(layer.id, { blendMode: e.currentTarget.value as BlendMode }, "Blend Mode"); editor.endEdit(); }}>
          {#each blendModes as b (b.id)}<option value={b.id}>{b.name}</option>{/each}
        </select>
        <p class="caption">{blendHint}</p></div>
    {/if}
    <div class="seed">
      <button class="btn small" disabled={locked} title={`A new random pattern for this layer (where its points, shapes or particles are), with the same settings (seed ${layer.seed})`}
        onclick={() => editor.newSeed(layer.id)}><Icon name="dice" size={12} /> Shuffle pattern</button>
    </div>
  </Section>

  {#each groups(type) as g (g)}
    {@const specs = type.params.filter((p) => p.group === g && isVisible(layer.content, p))}
    {#if specs.length}
      <Section title={heading(g)}>
        {#each specs as spec (spec.id)}
          <ParamControl {editor} {layer} {spec} disabled={locked} chooseImage={app.doc ? chooseImage : undefined} />
        {/each}
        {#if speedId && specs.some((s) => s.id === speedId) && !still}
          {#if type.motion.style === "continuous"}
            {@const n = editor.plan.cycles[layer.id] ?? 0}
            {@const pc = speedChange(editor.plan, layer.id) * 100}
            <p class="caption" class:warn-text={isAdjusted(editor.plan, layer.id)}>
              {n} {n === 1 ? type.motion.noun : `${type.motion.noun}s`} per loop (speed {pc >= 0 ? "+" : ""}{pc.toFixed(1)}% to fit). {type.motionNote}
            </p>
          {:else if type.motionNote}
            <p class="caption">{type.motionNote}</p>
          {/if}
        {/if}
      </Section>
    {/if}
  {/each}
</div>

<style>
  .inspector { display: flex; flex-direction: column; gap: 14px; padding: 14px; }
  .name { font-size: 14px; font-weight: 600; background: none; border-color: transparent; padding: 0 4px; margin: 0 -4px -12px; }
  .name:hover:not(:disabled) { border-color: var(--line); }
  .name:disabled { color: var(--text); }
  .type { margin-top: 0; }
  .locked { display: flex; gap: 0.3rem; align-items: center; color: var(--light-gold); margin-top: -8px; }
  .labelled { display: flex; flex-direction: column; gap: 4px; }
  .seed { display: flex; align-items: center; justify-content: space-between; }
  p { margin: 0; }
</style>
