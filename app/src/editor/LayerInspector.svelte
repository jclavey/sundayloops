<script lang="ts">
  // The selected layer: its name, the layer's own settings (type for the
  // background, opacity and blend for the rest, Shuffle pattern), then its
  // type's settings in their declared groups, each shown only when it applies.
  // Motion comes first after Layer (design critique F20). Groups named for the
  // loop style ("Motion: wander") are headed just "Motion": the style is for the
  // assistant and the checks; the caption says what it means here. Settings
  // declared `advanced` go under the section's "More…", closed each time.
  import { isVisible, layerMotion, motionNote, speedParam } from "../core/content";
  import { Popover } from "bits-ui";
  import { blendModes, groups, type BlendMode } from "../core/declarations";
  import type { Layer } from "../core/project";
  import type { LibrarySprite } from "../files/spriteLibrary";
  import type { ParamSpec } from "../core/declarations";
  import { speedChange } from "../core/solver";
  import Icon from "../ui/Icon.svelte";
  import { askText } from "../ui/askText";
  import { touchInterface } from "../shell/platform";
  import Section from "../ui/Section.svelte";
  import Slider from "../ui/Slider.svelte";
  import AddGallery from "./AddGallery.svelte";
  import type { AppState } from "./app.svelte";
  import ParamControl from "./ParamControl.svelte";
  import { positions } from "./positions";

  let { app, layer }: { app: AppState; layer: Layer } = $props();
  const editor = $derived(app.editor);
  let bgOpen = $state(false);
  const isBackground = $derived(editor.project.layers[0]?.id === layer.id);
  const locked = $derived(layer.isLocked);
  const type = $derived(layer.content.type);
  const speedId = $derived(speedParam(type));
  /** How it moves as set: Sprites drift or travel by their Movement. */
  const layerMove = $derived(layerMotion(layer.content));
  const note = $derived(motionNote(layer.content));
  const still = $derived(speedId !== undefined && layer.content.params[speedId] === 0);

  const blendHint = $derived(blendModes.find((b) => b.id === layer.blendMode)?.hint ?? "");
  const heading = (group: string) => group.startsWith("Motion:") ? "Motion" : group;
  const isMotion = (group: string) => group === "Motion" || group.startsWith("Motion:");
  /** Motion's group first, the rest in their declared order. */
  const sections = $derived([...groups(type).filter(isMotion), ...groups(type).filter((g) => !isMotion(g))]);
  /** What the motion does, in the Motion heading's ⓘ (it was a caption, too long over the settings). */
  const motionInfo = $derived.by(() => {
    const m = layerMove;
    if (!speedId || still || m.style !== "continuous") return note || undefined;
    const n = editor.plan.cycles[layer.id] ?? 0, pc = speedChange(editor.plan, layer.id) * 100;
    return `${n} ${n === 1 ? m.noun : `${m.noun}s`} per loop (speed ${pc >= 0 ? "+" : ""}${pc.toFixed(1)}% to fit). ${note ?? ""}`.trim();
  });
  /** Whether a setting's label would repeat its section's heading ("Arrangement" under Arrangement, "Colour" under Colours; critique F15):
   *  colours or an image alone in its section, or a choice leading it. */
  const isBare = (spec: ParamSpec, index: number, count: number, g: string) => (spec.label === heading(g) || `${spec.label}s` === heading(g))
    && ((count === 1 && (spec.type.kind === "colors" || spec.type.kind === "image")) || (index === 0 && spec.type.kind === "choice"));
  /** The section holding a position the preview can drag: says so (the settings are under More…). */
  const points = $derived(locked ? [] : positions(layer));
  const dragHint = (g: string) => points.some((p) => p.x.group === g) ? (points.length > 1 ? "Drag in the preview to move the start or end." : "Drag in the preview to move it.") : "";
  /** Sections whose "More…" is open (closed again for another layer, which remakes this). */
  let more = $state<Record<string, boolean>>({});

  async function chooseImage() { return app.doc?.importImage(); }
  /** Layer types whose image can come from the built-in sprite library. */
  const libraryTypes = ["sprites", "picture"];
  /** A library sprite, copied into the project's assets; full-frame artwork also sets a Picture to Fill frame (one undo step). */
  async function pickSprite(spec: ParamSpec, s: LibrarySprite) {
    const name = await app.doc?.importLibrarySprite(s);
    if (!name) return;
    const values: Record<string, string> = { [spec.id]: name };
    if (s.fit === "fill" && type.params.some((p) => p.id === "fit")) values.fit = "fill";
    editor.setSettings(layer.id, values, "Image");
  }
  const spritePicker = (spec: ParamSpec) =>
    app.doc && spec.type.kind === "image" && libraryTypes.includes(type.id) ? (s: LibrarySprite) => pickSprite(spec, s) : undefined;
  const touch = touchInterface();
  async function rename() {
    const id = layer.id;
    const name = await askText({ title: "Rename layer", value: layer.name, action: "Rename" });
    if (name !== null && name !== editor.project.layers.find((l) => l.id === id)?.name) {
      editor.setLayer(id, { name }, "Rename Layer");
      editor.endEdit();
    }
  }
</script>

<div class="inspector">
  {#if touch}
    <!-- The iPad: renamed in a dialog, above the keyboard, rather than in place. -->
    <div class="name-row">
      <span class="name-text">{layer.name}</span>
      <button class="btn small" disabled={locked} onclick={rename}>Rename…</button>
    </div>
  {:else}
    <input class="name" aria-label="Layer name" value={layer.name} disabled={locked}
      oninput={(e) => editor.setLayer(layer.id, { name: e.currentTarget.value }, "Rename Layer")} onchange={() => editor.endEdit()} />
  {/if}
  {#if layer.name.trim() !== type.name}<div class="caption type">{type.name}</div>{/if}
  {#if locked}
    <div class="caption locked"><Icon name="lock" size={12} /> Locked. Unlock it in the layer list to edit.</div>
  {/if}

  <Section title="Layer">
    {#if isBackground}
      <div class="labelled"><label for="bg-type">Type</label>
        <Popover.Root bind:open={bgOpen}>
          <Popover.Trigger id="bg-type" class="btn type-btn" disabled={locked} title="Change the background to another type, keeping its colours">
            {type.name}<Icon name="chevron-down" size={12} />
          </Popover.Trigger>
          <Popover.Portal>
            <Popover.Content class="popover" side="left" align="start" sideOffset={10} collisionPadding={10}>
              <AddGallery {app} mode="background" onpicked={() => (bgOpen = false)} />
            </Popover.Content>
          </Popover.Portal>
        </Popover.Root></div>
    {:else}
      <Slider id="layer-opacity" label="Opacity" value={layer.opacity} min={0} max={1} disabled={locked} text={`${Math.round(layer.opacity * 100)}%`}
        reset={type.defaultOpacity} parse={(s) => { const n = parseFloat(s.replace(",", ".")); return Number.isFinite(n) ? n / 100 : undefined; }}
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

  {#each sections as g (g)}
    {@const specs = type.params.filter((p) => p.group === g && isVisible(layer.content, p))}
    {@const basic = specs.filter((p) => !p.advanced)}
    {@const extra = specs.filter((p) => p.advanced)}
    {#if specs.length}
      <Section title={heading(g)} info={isMotion(g) ? motionInfo : undefined}>
        {#each basic as spec, i (spec.id)}
          <ParamControl {editor} {layer} {spec} disabled={locked} chooseImage={app.doc ? chooseImage : undefined} pickSprite={spritePicker(spec)}
            bare={isBare(spec, i, specs.length, g)} />
        {/each}
        {#if dragHint(g)}<p class="caption">{dragHint(g)}</p>{/if}
        {#if extra.length}
          <button class="more" aria-expanded={!!more[g]} onclick={() => (more[g] = !more[g])}
            title={more[g] ? "Hide the finer settings" : `Finer settings: ${extra.map((p) => p.label).join(", ")}`}>
            <span class="chev" class:open={more[g]}><Icon name="chevron" size={11} /></span>{more[g] ? "Less" : "More…"}
          </button>
          {#if more[g]}
            {#each extra as spec (spec.id)}
              <ParamControl {editor} {layer} {spec} disabled={locked} chooseImage={app.doc ? chooseImage : undefined} pickSprite={spritePicker(spec)} />
            {/each}
          {/if}
        {/if}
      </Section>
    {/if}
  {/each}
</div>

<style>
  :global(.type-btn) { justify-content: space-between; width: 100%; box-sizing: border-box; }
  .inspector { display: flex; flex-direction: column; gap: 14px; padding: 14px; }
  .name-row { display: flex; align-items: center; gap: 8px; }
  .name-text { flex: 1; min-width: 0; font-size: 14px; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .name { font-size: 14px; font-weight: 600; background: none; border-color: transparent; padding: 0 4px; margin: 0 -4px; }
  .name:hover:not(:disabled) { border-color: var(--line); }
  .name:disabled { color: var(--text); }
  /* Tucked under the name (the column's gap is for sections). */
  .type { margin-top: -12px; }
  .more { align-self: flex-start; display: flex; align-items: center; gap: 4px; padding: 2px 6px 2px 2px; margin-left: -2px;
    border: none; border-radius: 4px; background: none; color: var(--text-2); font: inherit; font-size: 12px; }
  .more:hover { color: var(--text); background: #ffffff0d; }
  .chev { display: flex; transition: transform 0.12s; }
  .chev.open { transform: rotate(90deg); }
  @media (prefers-reduced-motion: reduce) { .chev { transition: none; } }
  .locked { display: flex; gap: 0.3rem; align-items: center; color: var(--light-gold); margin-top: -8px; }
  .labelled { display: flex; flex-direction: column; gap: 4px; }
  .seed { display: flex; align-items: center; justify-content: space-between; }
  p { margin: 0; }
</style>
