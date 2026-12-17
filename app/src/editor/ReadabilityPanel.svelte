<script lang="ts">
  // The readability chip's popover (design critique F9): what the result
  // means, and the fixes, each one click and one undo step. Too bright:
  // darken the grade just enough, dim behind the lyrics. Flashes: the layers
  // with a flicker, twinkle or glint turned up, to select. Whole design for
  // the rest. The chip checks again after each change, so this follows.
  import { gradeSettings } from "../core/limits";
  import { neutralGrade } from "../core/project";
  import Icon from "../ui/Icon.svelte";
  import type { AppState } from "./app.svelte";
  import { gradeText } from "./format";
  import { brightnessPasses, flashPasses } from "../checks/comfort";
  import { brightnessToFit, flickeringLayers, readabilityStatus } from "./readabilityText";

  let { app, close }: { app: AppState; close: () => void } = $props();
  const editor = $derived(app.editor);
  const check = $derived(app.readability);
  const r = $derived(check.result);
  const status = $derived(r ? readabilityStatus(r) : null);
  const g = $derived(editor.project.grade);

  const brightnessSetting = gradeSettings.find((s) => s.id === "brightness")!;
  const bright = $derived(!!r && !brightnessPasses(r));
  const flash = $derived(!!r && !flashPasses(r));
  /** Only from a result for the project as it is, so a second click doesn't darken twice. */
  const darkerTo = $derived(r && !check.stale ? brightnessToFit(r, g.brightness, brightnessSetting.min) : undefined);
  const flickering = $derived(flash ? flickeringLayers(editor.project.layers) : []);

  function darken() {
    if (darkerTo === undefined) return;
    const b = darkerTo;
    editor.endEdit();
    editor.perform("Darken for Lyrics", (q) => ({ ...q, grade: { ...q.grade, brightness: b } }));
    editor.endEdit();
  }

  function dimBehindLyrics() {
    editor.endEdit();
    editor.perform("Text Safe", (q) => ({ ...q, grade: { ...q.grade, textSafe: "centre", textSafeAmount: q.grade.textSafeAmount || neutralGrade.textSafeAmount } }));
    editor.endEdit();
    app.showLyrics = true;
  }

  function select(id: string) { editor.selected = id; close(); }
</script>

<div class="panel">
  {#if status}
    <div class="head" class:warn-text={!status.ok}>
      <Icon name={status.ok ? "check" : "warning"} size={13} />
      <span>{status.label}</span>
    </div>
    {#each status.meaning.split("\n\n") as para}<p>{para}</p>{/each}
    {#if check.stale}<p class="caption">Checking again after your change…</p>{/if}

    {#if bright}
      <div class="fixes">
        {#if darkerTo !== undefined}
          <button class="btn small" title="Lowers Brightness under Whole design just enough for lyrics to read" onclick={darken}>
            Lower Brightness to {gradeText("brightness", brightnessSetting.format, darkerTo)}
          </button>
        {/if}
        {#if g.textSafe === "off"}
          <button class="btn small" title="Turns on Text safe, which darkens where the lyrics go, and shows the sample lyrics" onclick={dimBehindLyrics}>
            Dim behind lyrics
          </button>
        {/if}
      </div>
      <p class="caption">Or use darker colours, or lower the opacity of the brightest layers.</p>
    {/if}

    {#if flash}
      {#if flickering.length}
        <p class="caption">These layers flicker or twinkle. Slow it, or make it fainter.</p>
        <div class="fixes">
          {#each flickering as l (l.id)}<button class="btn small" onclick={() => select(l.id)}>{l.name}</button>{/each}
        </div>
      {:else}
        <p class="caption">Look for a layer that moves or changes quickly, and slow it or make it fainter.</p>
      {/if}
    {/if}

    {#if !status.ok}
      <button class="link" onclick={() => select("")}>Open Whole design</button>
    {/if}
  {:else}
    <p>Checking whether white lyrics will read over this design…</p>
  {/if}
</div>

<style>
  .panel { width: 280px; display: flex; flex-direction: column; gap: 8px; }
  .head { display: flex; align-items: center; gap: 6px; font-weight: 600; }
  .fixes { display: flex; flex-wrap: wrap; gap: 6px; }
  p { margin: 0; line-height: 1.4; }
  .link { align-self: flex-start; border: none; background: none; padding: 0; font: inherit; font-size: 12px; color: var(--text-2);
    text-decoration: underline; text-underline-offset: 2px; text-decoration-color: var(--text-3); cursor: default; }
  .link:hover { color: var(--text); }
</style>
