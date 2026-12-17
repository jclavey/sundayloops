<script lang="ts">
  // Text-safe dimming: where (Off, Centre, Lower third) and how much. In Whole
  // design and in the Lyrics popover, which edit the same grade settings.
  import { neutralGrade } from "../core/project";
  import Segmented from "../ui/Segmented.svelte";
  import Slider from "../ui/Slider.svelte";
  import type { Editor } from "./editor.svelte";

  let { editor, idPrefix = "" }: { editor: Editor; idPrefix?: string } = $props();
  const g = $derived(editor.project.grade);
</script>

<div class="labelled"><span>Dim</span>
  <Segmented label="Dim" value={g.textSafe} change={(v) => { editor.endEdit(); editor.setGrade({ textSafe: v }, "Text Safe"); editor.endEdit(); }}
    options={[{ value: "off", label: "Off" }, { value: "centre", label: "Centre" }, { value: "lowerThird", label: "Lower third" }]} /></div>
{#if g.textSafe !== "off"}
  <Slider id={`${idPrefix}text-safe`} label="Amount" value={g.textSafeAmount} min={0} max={1} text={g.textSafeAmount.toFixed(2)} reset={neutralGrade.textSafeAmount}
    input={(v) => editor.setGrade({ textSafeAmount: v }, "Text Safe Amount")} change={() => editor.endEdit()} />
{/if}

<style>
  .labelled { display: flex; flex-direction: column; gap: 4px; }
</style>
