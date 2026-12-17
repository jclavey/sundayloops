<script lang="ts">
  // Copy Details: a problem's sentence, the system's own error and what it
  // happened on (version, system, GPU), for a bug report. Never shown, only copied.
  import { gpuInfo } from "../render/renderer";
  import { detailsText, type Problem } from "./errors";

  let { problem, light = false }: { problem: Problem; light?: boolean } = $props();
  let copied = $state(false);

  async function copy() {
    const text = await detailsText(problem, gpuInfo);
    try { await navigator.clipboard.writeText(text); } catch {
      // Without clipboard access: copy from a field, as a menu would.
      const field = Object.assign(document.createElement("textarea"), { value: text });
      document.body.append(field);
      field.select();
      document.execCommand("copy");
      field.remove();
    }
    copied = true;
    setTimeout(() => (copied = false), 1500);
  }
</script>

<button class="btn small" class:light onclick={copy} title="Copies what went wrong, with the system's own message, for a bug report">
  {copied ? "Copied" : "Copy Details"}</button>

<style>
  /* On a coloured banner: a quiet button in the banner's own tint. */
  .light { background: #ffffff1f; border-color: #ffffff30; color: inherit; }
  .light:hover:not(:disabled) { background: #ffffff2e; }
</style>
