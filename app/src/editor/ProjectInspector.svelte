<script lang="ts">
  // The project's palette, text-safe dimming (next, since lyrics come first), motion intensity and final grade.
  import { isLinked } from "../core/content";
  import { palettes as builtInPalettes, standardPalette } from "../core/declarations";
  import { pickColors } from "../core/color";
  import { gradeSettings, motionIntensityRange, type GradeNumber } from "../core/limits";
  import { paletteCount, paletteFromImage, randomPalette, schemes } from "../core/palettes";
  import { neutralGrade } from "../core/project";
  import { pickImage } from "../files/pickImage";
  import { separator, type MenuEntry } from "../ui/menu";
  import Menu from "../ui/Menu.svelte";
  import Section from "../ui/Section.svelte";
  import Slider from "../ui/Slider.svelte";
  import Switch from "../ui/Switch.svelte";
  import type { AppState } from "./app.svelte";
  import ColorWells from "./ColorWells.svelte";
  import TextSafeControls from "./TextSafeControls.svelte";
  import { imageProblem } from "./errors";
  import { gradeText, intensityText, parseGrade, parseIntensity } from "./format";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
  const p = $derived(editor.project);
  const g = $derived(p.grade);

  const setPalette = (colors: readonly string[], name: string) => editor.perform(name, (q) => ({ ...q, palette: [...colors] }));

  function paletteEntries(): MenuEntry[] {
    const out: MenuEntry[] = [];
    for (const group of new Set(builtInPalettes.map((x) => x.group))) {
      out.push({ heading: group }, ...builtInPalettes.filter((x) => x.group === group).map((x) => ({ label: x.name, action: () => setPalette(x.colors, `Palette: ${x.name}`) })));
    }
    if (app.userPalettes.length) {
      out.push({ heading: "Yours" }, ...app.userPalettes.map((x) => ({ label: x.name, action: () => setPalette(x.colors, `Palette: ${x.name}`) })));
    }
    if (app.palettes) {
      const chosen = app.newProjectPaletteId ?? standardPalette.id;
      out.push(separator, { label: "New Projects Start With", items: [...builtInPalettes, ...app.userPalettes].map((x) => ({
        label: x.name, checked: x.id === chosen, action: () => void app.setNewProjectPalette(x, standardPalette.id) })) });
      if (app.userPalettes.length) {
        out.push({ label: "Move to Trash", items: app.userPalettes.map((x) => ({ label: x.name, action: () => void app.deletePalette(x) })) });
      }
    }
    return out;
  }

  const randomEntries = (): MenuEntry[] => [
    { label: "Any", action: () => setPalette(randomPalette(newSeed()), "Random Palette") },
    ...schemes.map((s) => ({ label: s[0].toUpperCase() + s.slice(1), action: () => setPalette(randomPalette(newSeed(), s), "Random Palette") })),
  ];
  const newSeed = () => 1 + Math.floor(Math.random() * 0xfffffffe);

  async function fromImage() {
    const { invoke } = await import("@tauri-apps/api/core");
    const path = await pickImage();
    if (!path) return;
    try {
      const bytes = await invoke<ArrayBuffer>("read_file", { path });
      setPalette(await paletteFromImage(new Blob([bytes])), "Palette from Image");
      app.error = null;
    } catch (e) {
      app.error = imageProblem(path.split(/[\\/]/).pop() ?? path, e);
    }
  }

  /** The layers following the palette, top first as the layer list shows them, hidden ones marked (critique F17). */
  const following = $derived(p.layers.filter((l) => l.content.type.params.some((s) => isLinked(l.content, s.id)))
    .map((l) => l.isVisible ? l.name : `${l.name} (hidden)`).reverse());
  const vignettePalette = $derived(g.vignetteColor === "palette");
  const vignetteRGB = $derived(vignettePalette ? (pickColors({ pick: "darkest", n: 1 }, [...p.palette], 1, 1)[0] ?? "#000000") : g.vignetteColor);
  const gradeIsNeutral = $derived(gradeSettings.every((s) => g[s.id] === (s.default ?? 0)) && g.vignetteColor === "#000000");
</script>

<!-- A grade slider, by setting. -->
{#snippet grade(id: GradeNumber)}
  {@const s = gradeSettings.find((x) => x.id === id)!}
  <Slider id={`grade-${s.id}`} label={s.label} value={g[s.id]} min={s.min} max={s.max} text={gradeText(s.id, s.format, g[s.id])}
    reset={neutralGrade[s.id]} parse={(t) => parseGrade(s.id, t)}
    input={(v) => editor.setGrade({ [s.id]: v }, s.label)} change={() => editor.endEdit()} />
{/snippet}

<div class="inspector">
  <div class="head">
    <h2 class="title">Whole design</h2>
    <div class="caption">Settings for every layer at once</div>
  </div>

  <Section title="Palette">
    <ColorWells colors={p.palette} min={paletteCount.min} max={paletteCount.max}
      input={(c) => editor.setProject({ palette: c }, "Palette")} change={() => editor.endEdit()} />
    <div class="buttons">
      <Menu entries={paletteEntries} class="btn small">Palettes</Menu>
      <Menu entries={randomEntries} class="btn small">Random</Menu>
    </div>
    <div class="buttons">
      {#if app.doc}<button class="btn small" onclick={fromImage}>From image…</button>{/if}
      {#if app.palettes}<button class="btn small" title="Save these colours under a name, to use again from Palettes" onclick={() => app.savePalette()}>Save palette…</button>{/if}
    </div>
    <p class="caption">{following.length ? `Followed by: ${following.join(", ")}` : "No layer follows the palette. Turn on Palette by a layer's colours to use it."}</p>
  </Section>

  <Section title="Text safe">
    <TextSafeControls {editor} />
    <p class="caption">Darkens where the lyrics go, so they read over a busy design. The Lyrics button below the preview shows sample text there.</p>
  </Section>

  <Section title="Motion">
    <Slider id="intensity" label="Intensity" value={p.loop.motionIntensity} min={motionIntensityRange.min} max={motionIntensityRange.max}
      text={intensityText(p.loop.motionIntensity)} reset={1} parse={parseIntensity}
      input={(v) => editor.setLoop({ motionIntensity: v }, "Motion Intensity")} change={() => editor.endEdit()} />
    <p class="caption">Scales every layer's speed: 100% is as set. Each stays within its own range.</p>
  </Section>

  <Section title="Final adjustments">
    <!-- Each colour sits after its amount; groups are spaced apart. -->
    <div class="group">
      {@render grade("brightness")}
      {@render grade("contrast")}
      {@render grade("saturation")}
    </div>
    <div class="group">
      {@render grade("tintAmount")}
      <div class="colour-row">
        <span>Tint colour</span>
        <input type="color" aria-label="Tint colour" value={g.tint.toLowerCase()}
          oninput={(e) => editor.setGrade({ tint: e.currentTarget.value.toUpperCase() }, "Tint Colour")} onchange={() => editor.endEdit()} />
      </div>
    </div>
    <div class="group">
      {@render grade("vignette")}
      <div class="colour-row">
        <span>Vignette colour</span>
        <span class="caption">Palette</span>
        <Switch label="Vignette follows the palette" title="Fade towards the palette's darkest colour" checked={vignettePalette}
          change={(on) => editor.perform(on ? "Vignette Follows Palette" : "Vignette Colour", (q) => ({ ...q, grade: { ...q.grade, vignetteColor: on ? "palette" : vignetteRGB } }))} />
        <input type="color" aria-label="Vignette colour" title="What the vignette fades towards (black by default)" value={vignetteRGB.toLowerCase()} disabled={vignettePalette}
          oninput={(e) => editor.setGrade({ vignetteColor: e.currentTarget.value.toUpperCase() }, "Vignette Colour")} onchange={() => editor.endEdit()} />
      </div>
    </div>
    <div class="group">
      {@render grade("bloom")}
      {@render grade("bloomSize")}
      <p class="caption">A soft glow round the bright parts: lines, lights and sparks.</p>
    </div>
    <div>
      <!-- Text-safe dimming has its own section, so it's kept. -->
      <button class="btn small" disabled={gradeIsNeutral} title="Brightness, contrast, saturation, tint, vignette and bloom back to no change"
        onclick={() => editor.perform("Reset Final Adjustments", (q) => ({ ...q, grade: { ...neutralGrade, textSafe: q.grade.textSafe, textSafeAmount: q.grade.textSafeAmount } }))}>Reset adjustments</button>
    </div>
  </Section>

</div>

<style>
  .inspector { display: flex; flex-direction: column; gap: 14px; padding: 14px; }
  .head { display: flex; flex-direction: column; gap: 0; }
  .title { margin: 0; font-size: 14px; font-weight: 600; line-height: 26px; }
  .buttons { display: flex; gap: 6px; flex-wrap: wrap; }
  .group { display: flex; flex-direction: column; gap: 8px; }
  .group + .group { margin-top: 6px; }
  .colour-row { display: flex; align-items: center; gap: 6px; }
  .colour-row > span:first-child { flex: 1; }
  p { margin: 0; }
</style>
