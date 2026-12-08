<script lang="ts">
  // Shown at launch, with no project open: start a new one, or open one (StartView).
  import icon from "../../src-tauri/icons/128x128@2x.png";
  import { baseName, folderName, stem } from "../files/document.svelte";
  import Icon from "../ui/Icon.svelte";
  import { shortcut } from "../ui/menu";
  import Thumb from "../ui/Thumb.svelte";
  import type { AppState } from "./app.svelte";
  import { projectFileThumb } from "./thumbs";

  let { app }: { app: AppState } = $props();
  const doc = $derived(app.doc!);
  $effect(() => { void doc.refreshRecent(); });
</script>

<div class="start">
  <div class="actions">
    <div class="brand"><img src={icon} alt="" width="44" height="44" /><span>SundayLoops</span></div>
    <button class="action" onclick={() => void doc.newProject()}><Icon name="plus" /> New Project<span class="key">{shortcut("Mod+N")}</span></button>
    <button class="action" onclick={() => (app.showPresets = true)}><Icon name="grid" /> New from Preset…<span class="key">{shortcut("Mod+Shift+N")}</span></button>
    <button class="action" onclick={() => void doc.openDialog()}><Icon name="folder" /> Open…<span class="key">{shortcut("Mod+O")}</span></button>
  </div>
  <div class="recent">
    <h3>Recent</h3>
    {#if !doc.untitledHasChanges && doc.recent.length === 0}
      <p class="muted">Projects you open or save will be listed here.</p>
    {:else}
      <div class="list">
        {#if doc.untitledHasChanges}
          <button class="row" onclick={() => void doc.resumeUntitled()}>
            <span class="pic"><Thumb src={projectFileThumb(doc.untitled, Date.now())} /></span>
            <span class="text"><span class="title">Untitled</span><span class="caption">Unsaved changes, kept from last time</span></span>
          </button>
        {/if}
        {#each doc.recent as path (path)}
          <button class="row" title={path} onclick={() => void doc.open(path)}>
            <span class="pic"><Thumb src={projectFileThumb(path)} alt={baseName(path)} /></span>
            <span class="text"><span class="title">{stem(path)}</span><span class="caption">{folderName(path)}</span></span>
          </button>
        {/each}
      </div>
    {/if}
  </div>
</div>

<style>
  .start { display: flex; height: 100%; min-height: 0; background: var(--bg); }
  .actions { width: 260px; flex: none; padding: 24px; box-sizing: border-box; background: var(--panel); display: flex; flex-direction: column; gap: 8px; }
  .brand { display: flex; align-items: center; gap: 10px; margin-bottom: 14px; font-size: 19px; font-weight: 600; }
  .action { display: flex; align-items: center; gap: 8px; padding: 9px 12px; border: none; border-radius: 8px; background: #ffffff0a; text-align: left; }
  .action:hover { background: #ffffff1a; }
  .key { margin-left: auto; color: var(--text-3); font-size: 12px; }
  .recent { flex: 1; min-width: 0; display: flex; flex-direction: column; }
  h3 { margin: 0; padding: 24px 24px 8px; font-size: 11.5px; font-weight: 600; color: var(--text-3); }
  p { margin: 0 24px; }
  .list { overflow-y: auto; padding: 0 16px 16px; display: flex; flex-direction: column; gap: 4px; }
  .row { display: flex; align-items: center; gap: 12px; padding: 8px; border: none; border-radius: 8px; background: none; text-align: left; }
  .row:hover { background: #ffffff14; }
  .pic { width: 112px; flex: none; }
  .text { display: flex; flex-direction: column; gap: 3px; min-width: 0; }
  .title { font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .caption { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
</style>
