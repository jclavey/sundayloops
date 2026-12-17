<script lang="ts">
  // The Lyrics button's popover (design critique F9): sample lyrics on or off,
  // their font, and the text-safe dimming they sit on (the same settings as
  // Whole design's Text safe). The sample lyrics are never exported.
  import Icon from "../ui/Icon.svelte";
  import Menu from "../ui/Menu.svelte";
  import Switch from "../ui/Switch.svelte";
  import type { AppState } from "./app.svelte";
  import { fontEntries } from "./lyricsFonts";
  import TextSafeControls from "./TextSafeControls.svelte";

  let { app }: { app: AppState } = $props();
</script>

<div class="lyrics">
  <div class="row">
    <span>Show sample lyrics</span>
    <Switch label="Show sample lyrics" checked={app.showLyrics} change={(on) => (app.showLyrics = on)} />
  </div>
  <div class="row">
    <span>Font</span>
    <Menu class="btn small font" entries={() => fontEntries(app)} align="end"
      title="Pick the font your lyrics slides use">{app.lyricsFont || "System"}<Icon name="chevron-down" size={11} /></Menu>
  </div>
  <p class="caption">Shown where the text-safe area is. Never exported.</p>
  <div class="section">
    <h3>Text safe</h3>
    <TextSafeControls editor={app.editor} idPrefix="lyrics-" />
    <p class="caption">Darkens where the lyrics go. Also in Whole design.</p>
  </div>
</div>

<style>
  .lyrics { width: 260px; display: flex; flex-direction: column; gap: 8px; }
  .row { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
  :global(.btn.font) { gap: 4px; max-width: 150px; }
  .section { display: flex; flex-direction: column; gap: 8px; padding-top: 10px; margin-top: 2px; border-top: 1px solid #ffffff14; }
  h3 { margin: 0; font-size: 12px; font-weight: 600; color: var(--text-2); }
  p { margin: 0; }
</style>
