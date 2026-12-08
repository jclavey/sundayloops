<script lang="ts">
  // Sample lyrics over the preview, where the text-safe area is (SampleLyrics
  // in the Mac app). Drawn by the window, never rendered into the export.
  import { lyricsLayout } from "../core/lyrics";
  import type { Grade } from "../core/project";

  let { area, font, width, height }: { area: Grade["textSafe"]; font: string; width: number; height: number } = $props();
  // The preview is 16:9, fitted in the view.
  const w = $derived(Math.min(width, (height * 16) / 9));
  const h = $derived((w * 9) / 16);
  const size = $derived(h * lyricsLayout.size);
  const family = $derived(font ? `"${font}", var(--font)` : "var(--font)");
</script>

<div class="lyrics" aria-hidden="true" style:top={`${(height - h) / 2 + h * lyricsLayout.centreY(area)}px`}
  style:max-width={`${w * lyricsLayout.maxWidth}px`} style:font-size={`${size}px`} style:line-height={`${size * 1.2 + h * lyricsLayout.lineSpacing}px`}
  style:font-family={family} style:text-shadow={`0 ${h * 0.003}px ${h * 0.012}px #0009`}>{lyricsLayout.text}</div>

<style>
  .lyrics { position: absolute; left: 50%; transform: translate(-50%, -50%); width: max-content; color: #fff; font-weight: 600;
    text-align: center; white-space: pre-line; pointer-events: none; }
</style>
