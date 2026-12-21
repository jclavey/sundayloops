<script lang="ts">
  // The control for one setting, chosen by its kind (ParamControl.swift).
  import type { ParamSpec } from "../core/declarations";
  import { colors as contentColors, image, isLinked } from "../core/content";
  import type { Layer } from "../core/project";
  import { Popover } from "bits-ui";
  import type { LibrarySprite } from "../files/spriteLibrary";
  import SpritePicker from "./SpritePicker.svelte";
  import { displayName } from "../files/assets";
  import Icon from "../ui/Icon.svelte";
  import Menu from "../ui/Menu.svelte";
  import Segmented from "../ui/Segmented.svelte";
  import Slider from "../ui/Slider.svelte";
  import Switch from "../ui/Switch.svelte";
  import ColorWells from "./ColorWells.svelte";
  import type { Editor } from "./editor.svelte";
  import { formatValue, stepFor } from "./format";

  // `bare`: the section's heading already names this setting ("Colours" under Colours, "Arrangement" under
  // Arrangement), so its label isn't repeated (a choice keeps it for screen readers).
  // `pickSprite`: the image can come from the built-in sprite library (Sprites and Picture), so Choose… opens
  // the library's picker, with Import… in it, rather than the file dialog.
  let { editor, layer, spec, disabled = false, chooseImage, pickSprite, bare = false }: {
    editor: Editor; layer: Layer; spec: ParamSpec; disabled?: boolean; chooseImage?: () => Promise<string | undefined>;
    pickSprite?: (s: LibrarySprite) => Promise<void>; bare?: boolean;
  } = $props();
  let pickerOpen = $state(false);

  const value = $derived(layer.content.params[spec.id]);
  const set = (v: number | string | string[] | boolean) => editor.setSetting(layer.id, spec.id, v, spec.label);
  const done = () => editor.endEdit();
  const once = (v: number | string | string[] | boolean) => { done(); set(v); done(); };
  const t = $derived(spec.type);
  const id = $derived(`${layer.id}-${spec.id}`);
</script>

{#if t.kind === "number"}
  <Slider {id} label={spec.label} value={value as number} min={t.min} max={t.max} step={stepFor(t.format)} {disabled}
    text={formatValue(t.format, value as number)} input={set} change={done} reset={spec.default as number} />
{:else if t.kind === "signedSpeed"}
  {@const v = value as number}
  <Segmented label={spec.label} {disabled} value={v === 0 ? 0 : v > 0 ? 1 : -1}
    options={[{ value: 0, label: "Still" }, { value: 1, label: t.directions[0] }, { value: -1, label: t.directions[1] }]}
    change={(d) => once(d * (v !== 0 ? Math.abs(v) : t.min + (t.max - t.min) / 5))} />
  {#if v !== 0}
    <Slider {id} label={spec.label} value={Math.abs(v)} min={t.min} max={t.max} step={stepFor(t.format)} {disabled}
      text={formatValue(t.format, Math.abs(v))} input={(x) => set(Math.sign(v) * x)} change={done}
      reset={(spec.default as number) !== 0 ? Math.abs(spec.default as number) : undefined} />
  {/if}
{:else if t.kind === "choice"}
  {#if t.choices.length <= 3}
    <div class="labelled">{#if !bare}<span>{spec.label}</span>{/if}
      <Segmented label={spec.label} {disabled} value={value as string} options={t.choices.map((c) => ({ value: c.id, label: c.label }))} change={(c) => once(c)} /></div>
  {:else}
    <div class="labelled">{#if !bare}<label for={id}>{spec.label}</label>{/if}
      <select {id} {disabled} aria-label={bare ? spec.label : undefined} value={value as string} onchange={(e) => once(e.currentTarget.value)}>
        {#each t.choices as c (c.id)}<option value={c.id}>{c.label}</option>{/each}
      </select></div>
  {/if}
{:else if t.kind === "toggle"}
  <label class="check"><input type="checkbox" {disabled} checked={value as boolean} onchange={(e) => once(e.currentTarget.checked)} /> {spec.label}</label>
{:else if t.kind === "colors"}
  {@const linked = isLinked(layer.content, spec.id)}
  {@const cs = contentColors(layer.content, spec.id, [...editor.project.palette])}
  <div class="colour-head">
    <span>{bare ? "" : spec.label}</span>
    <span class="caption">Palette</span>
    <Switch label="Follow the palette" checked={linked} {disabled} change={(on) => editor.linkColors(layer.id, spec.id, on)}
      title="Follow the project palette. Turn off to choose this layer's own colours." />
  </div>
  {#if linked}
    <!-- The palette's colours: a click opens Whole design, where the palette is (F17). -->
    <div class="swatches">
      {#each cs as c, i (i)}<button class="swatch" style:background={c} aria-label={`Palette colour ${i + 1}: edit the palette`}
        title="From the palette: click to change it in Whole design. Turn off Palette to choose this layer's own colours."
        onclick={() => (editor.selected = "")}></button>{/each}
    </div>
  {:else}
    <ColorWells colors={cs} min={t.min} max={t.max} {disabled} input={set} change={done} />
  {/if}
{:else if t.kind === "image"}
  {@const name = image(layer.content, spec.id)}
  {@const others = editor.assetNames.filter((a) => a !== name)}
  <div class="image-head">
    {#if bare && name}<span class="caption file" title={name}>{displayName(name)}</span>{:else if !bare}<span>{spec.label}</span>{/if}
    <span class="spacer"></span>
    {#if name}<button class="btn small" {disabled} onclick={() => once("")}>Clear</button>{/if}
    {#if others.length}
      <Menu class="btn small" title="Use an image already in this project" {disabled} align="end"
        entries={() => others.map((a) => ({ label: displayName(a), action: () => once(a) }))}><Icon name="image" size={13} /></Menu>
    {/if}
    {#if chooseImage && pickSprite}
      <Popover.Root bind:open={pickerOpen}>
        <Popover.Trigger class="btn small" {disabled} title="Choose from the sprite library, or import your own image">{name ? "Replace…" : "Choose…"}</Popover.Trigger>
        <Popover.Portal>
          <Popover.Content class="popover" side="left" align="start" sideOffset={10} collisionPadding={10}>
            <SpritePicker current={name}
              onpick={(s) => { pickerOpen = false; void pickSprite(s); }}
              onimport={async () => { pickerOpen = false; const n = await chooseImage(); if (n) once(n); }} />
          </Popover.Content>
        </Popover.Portal>
      </Popover.Root>
    {:else if chooseImage}
      <button class="btn small" {disabled} onclick={async () => { const n = await chooseImage(); if (n) once(n); }}>{name ? "Replace…" : "Choose…"}</button>
    {/if}
  </div>
  {#if name}
    {#if !bare}<div class="caption file below" title={name}>{displayName(name)}</div>{/if}
    {#if !editor.assetNames.includes(name)}<div class="caption warn-text">Missing from this project's assets.</div>{/if}
  {:else}
    <div class="caption">No image chosen. You can also drop one on the window.</div>
  {/if}
{/if}

<style>
  .labelled { display: flex; flex-direction: column; gap: 4px; }
  .check { display: flex; gap: 0.45rem; align-items: center; }
  .colour-head, .image-head { display: flex; align-items: center; gap: 6px; }
  .colour-head > span:first-child { flex: 1; }
  .swatches { display: flex; gap: 6px; flex-wrap: wrap; }
  .swatch { width: 34px; height: 20px; padding: 0; border: none; border-radius: 4px; box-shadow: 0 0 0 1px #ffffff33 inset; }
  .swatch:hover { box-shadow: 0 0 0 1px #ffffff33 inset, 0 0 0 2px var(--blue); }
  .spacer { flex: 1; }
  .file { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; min-width: 0; }
  .file.below { margin-top: -4px; }
</style>
