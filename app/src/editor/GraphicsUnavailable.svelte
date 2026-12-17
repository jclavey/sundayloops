<script lang="ts">
  // The whole window, when SundayLoops can't draw at all: no WebGPU in the
  // system's web view, or no graphics card it can use. It says only what's
  // wrong (F30): no advice, the details to copy, and Quit.
  import Icon from "../ui/Icon.svelte";
  import CopyDetails from "./CopyDetails.svelte";
  import type { Problem } from "./errors";

  let { problem, noWebGPU }: { problem: Problem; noWebGPU: boolean } = $props();
  const title = $derived(noWebGPU ? "SundayLoops can't draw on this computer" : "SundayLoops can't use this computer's graphics");
  const line = $derived(noWebGPU ? "Its system doesn't offer WebGPU, which SundayLoops needs to draw."
    : "No graphics card it can draw with was found.");
  const withText = $derived({ ...problem, text: `${title}. ${line}` });

  async function quit() {
    try { const { invoke } = await import("@tauri-apps/api/core"); await invoke("quit"); } catch { window.close(); }
  }
</script>

<div class="screen" role="alertdialog" aria-labelledby="gpu-title" aria-describedby="gpu-line">
  <div class="box">
    <Icon name="warning" size={28} />
    <h1 id="gpu-title">{title}</h1>
    <p id="gpu-line">{line}</p>
    <div class="actions">
      <CopyDetails problem={withText} />
      <button class="btn primary" onclick={quit}>Quit</button>
    </div>
  </div>
</div>

<style>
  .screen { position: fixed; inset: 0; z-index: 40; display: grid; place-items: center; background: var(--bg); }
  .box { width: min(440px, calc(100vw - 48px)); display: flex; flex-direction: column; align-items: flex-start; gap: 10px; color: var(--warn); }
  h1 { margin: 6px 0 0; font-size: 19px; font-weight: 600; color: var(--text); text-wrap: balance; }
  p { margin: 0; color: var(--text-2); line-height: 1.45; }
  .actions { display: flex; gap: 8px; align-self: flex-end; margin-top: 14px; }
  .actions :global(.btn) { height: 26px; font-size: 13px; }
</style>
