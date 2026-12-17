<script lang="ts">
  // Across the top: the project's name on the left (New from Preset… is in the File menu and on the start screen), Randomise (shown in the inspector's column) and Export on the right.
  import { stem } from "../files/document.svelte";
  import Icon from "../ui/Icon.svelte";
  import type { AppState } from "./app.svelte";

  let { app }: { app: AppState } = $props();
  const editor = $derived(app.editor);
  const saved = $derived(!!app.doc?.path);
  const fileStem = $derived(app.doc?.path ? stem(app.doc.path) : "");
  // Changes wait for File › Save (nothing is saved by itself).
  const edited = $derived(saved && !!app.doc?.unsaved);
</script>

<header class="toolbar">
  <!-- The file's name (to rename it, File › Save As…); untitled, the name Save As will suggest. -->
  <div class="project-name" title={!saved ? "Not saved yet. File › Save names the file."
      : edited ? "Changed since it was saved. File › Save keeps the changes." : "The project's file. To rename it, use File › Save As…"}>
    <span class="name">{saved ? fileStem : editor.project.name || "Untitled"}</span>
    {#if !saved}<span class="caption">Not saved</span>{:else if edited}<span class="caption">Edited</span>{/if}
  </div>
  <span class="spacer"></span>
  <!-- Randomise takes the inspector's column while it's open (Inspector.svelte). -->
  <button class="btn" class:on={app.showRandomise} aria-pressed={app.showRandomise}
    title="Variations of the design that keep to the brightness and flash limits" onclick={() => (app.showRandomise = !app.showRandomise)}>
    <Icon name="dice" size={14} /> Randomise</button>
  <button class="btn primary" onclick={() => (app.showExport = true)}>Export…</button>
</header>

<style>
  .toolbar { display: flex; align-items: center; gap: 8px; padding: 8px 12px; background: var(--panel); border-bottom: 1px solid #0006; }
  .project-name { display: flex; align-items: baseline; gap: 8px; min-width: 0; max-width: 360px; padding: 0 6px; }
  .name { font-weight: 600; font-size: 13.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .caption { white-space: nowrap; }
  .spacer { flex: 1; }
</style>
