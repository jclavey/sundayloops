<script lang="ts">
  // Across the top: the project's name on the left (New from Preset… is in the File menu and on the start screen), Randomise (shown in the inspector's column) and Export on the right.
  // On the iPad, which has no menu bar, Undo, Redo, Save and a ⋯ menu with all the menu bar's commands (commands.ts) come before them.
  import { stem } from "../files/document.svelte";
  import { touchInterface, videoExport } from "../shell/platform";
  import Icon from "../ui/Icon.svelte";
  import Menu from "../ui/Menu.svelte";
  import type { AppState } from "./app.svelte";
  import { moreEntries, type Actions } from "./commands";

  let { app, actions }: { app: AppState; actions: Actions } = $props();
  const noMenuBar = touchInterface();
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
  {#if noMenuBar}
    <button class="icon-btn" title={editor.canUndo ? `Undo ${editor.undoName ?? ""}`.trim() : "Undo"} aria-label="Undo" disabled={!editor.canUndo}
      onclick={() => editor.undo()}><Icon name="undo" /></button>
    <button class="icon-btn" title="Redo" aria-label="Redo" disabled={!editor.canRedo} onclick={() => editor.redo()}><Icon name="redo" /></button>
    <!-- Nothing to save once a saved project is unchanged; an untitled one can always be named. -->
    <button class="icon-btn" title="Save" aria-label="Save" disabled={!app.doc || (saved && !edited)} onclick={() => void app.doc?.save()}><Icon name="save" /></button>
    {#if app.doc}<Menu class="icon-btn" id="more-menu" title="More" label="More" align="end" entries={() => moreEntries(app, actions)}><Icon name="more" /></Menu>{/if}
    <span class="divider" aria-hidden="true"></span>
  {/if}
  <!-- Randomise takes the inspector's column while it's open (Inspector.svelte). -->
  <button class="btn" class:on={app.showRandomise} aria-pressed={app.showRandomise}
    title="Variations of the design that keep to the brightness and flash limits" onclick={() => (app.showRandomise = !app.showRandomise)}>
    <Icon name="dice" size={14} /> Randomise</button>
  {#if videoExport()}<button class="btn primary" onclick={() => (app.showExport = true)}>Export…</button>{/if}
</header>

<style>
  .toolbar { display: flex; align-items: center; gap: 8px; padding: 8px 12px; background: var(--panel); border-bottom: 1px solid #0006; }
  .project-name { display: flex; align-items: baseline; gap: 8px; min-width: 0; max-width: 360px; padding: 0 6px; }
  .name { font-weight: 600; font-size: 13.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .caption { white-space: nowrap; }
  .spacer { flex: 1; }
  .divider { width: 1px; align-self: stretch; margin: 4px 4px; background: var(--line); }
</style>
