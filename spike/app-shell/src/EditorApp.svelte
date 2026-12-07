<script lang="ts">
  // Step 3 of the app-shell spike: a minimal editor. Layer list on the left,
  // the live preview in the middle, settings on the right; File and Edit as
  // native menus in Tauri (keyboard shortcuts in a plain browser).
  import { onMount } from "svelte";
  import { Editor } from "./editor/editor.svelte";
  import LayerList from "./editor/LayerList.svelte";
  import LayerSettings from "./editor/LayerSettings.svelte";
  import ProjectSettings from "./editor/ProjectSettings.svelte";
  import { installMenus } from "./editor/menus.svelte";
  import { Document } from "./files/document";
  import { tauri } from "./files/assets";
  import { dragTest } from "./editor/dragtest";
  import { newLayer, newProject } from "./core/project";
  import { findType } from "./core/declarations";
  import { Renderer } from "./render/renderer";
  import { Preview, type PreviewStats } from "./render/preview";

  /** Scripted drags to run and save, then quit (SPIKE_RUN=editor). */
  let { autoTests = [] as { test: string; height: number }[], fileCheck = "", save = async (_n: string, _d: unknown) => {}, done = () => {} } = $props();

  const editor = new Editor(newProject("Untitled", [newLayer(findType("gradient")!, { followingPalette: true })]));
  let canvas: HTMLCanvasElement;
  let stats = $state<PreviewStats | null>(null);
  let error = $state("");
  let playing = $state(true);
  let previewHeight = $state(540);
  let preview: Preview | undefined;

  onMount(() => {
    let stopped = false;
    (async () => {
      try {
        const renderer = await Renderer.create();
        preview = await Preview.create(canvas, renderer);
        if (stopped) { preview.stop(); return; }
        preview.onStats = (s) => (stats = s);
        // Scenes go straight to the renderer, not through Svelte.
        editor.sink = (scene, t) => {
          preview!.duration = scene.duration;
          renderer.setScene(scene, editor.assets).then(() => preview!.changeApplied(t), (e) => (error = String(e)));
        };
        if (tauri() && !autoTests.length) {
          const doc = new Document(editor);
          editor.importImage = () => doc.importImage();
          await installMenus(editor, doc);
          const { getCurrentWindow } = await import("@tauri-apps/api/window");
          // Write any change still waiting for autosave, then close.
          const win = getCurrentWindow();
          await win.onCloseRequested(async () => { await doc.flush(); });
          await doc.start();
          if (fileCheck) {
            const { checkFiles } = await import("./files/filecheck");
            await save("files.json", await checkFiles(doc, editor, fileCheck));
            done();
          }
        } else {
          await editor.open("projects/heavy.json");
        }
        if (autoTests.length) {
          for (const { test, height } of autoTests) await save(`editor-${test}-${height}.json`, await dragTest(editor, preview, test, height));
          done();
        }
      } catch (e) { error = String(e); console.error(e); }
    })();
    return () => { stopped = true; preview?.stop(); };
  });

  $effect(() => { if (preview) preview.height = previewHeight; });
  $effect(() => { preview?.setPlaying(playing, editor.plan.duration); });

  function keydown(e: KeyboardEvent) {
    if ("__TAURI_INTERNALS__" in window) return;    // the native menus have the shortcuts
    const mod = e.metaKey || e.ctrlKey;
    if (mod && e.key.toLowerCase() === "z") { e.preventDefault(); if (e.shiftKey) editor.redo(); else editor.undo(); }
  }
</script>

<svelte:window onkeydown={keydown} />

<div class="app">
  <aside class="left"><LayerList {editor} /></aside>
  <main>
    <div class="canvas-wrap"><canvas bind:this={canvas}></canvas></div>
    <div class="bar">
      <button onclick={() => (playing = !playing)}>{playing ? "Pause" : "Play"}</button>
      <select bind:value={previewHeight}>
        {#each [360, 540, 720, 1080] as h (h)}<option value={h}>{h}p</option>{/each}
      </select>
      <span class="file">{editor.fileName}</span>
      {#if stats}
        <span class="stats">{stats.fps.toFixed(0)} fps · {stats.late} late · {stats.skipped} skipped · worst {stats.worstMs.toFixed(0)} ms
          {#if stats.changeMs != null}· change → frame {stats.changeMs.toFixed(1)} ms (worst {stats.changeWorstMs!.toFixed(1)}){/if}</span>
      {/if}
    </div>
    {#if error}<p class="error">{error}</p>{/if}
  </main>
  <aside class="right">
    {#if editor.layer}
      {#key editor.layer.id}<LayerSettings {editor} layer={editor.layer} />{/key}
    {:else}
      <ProjectSettings {editor} />
    {/if}
  </aside>
</div>

<style>
  .app { display: grid; grid-template-columns: 15rem minmax(0, 1fr) 23rem; height: 100vh; }
  aside { overflow-y: auto; padding: 0.75rem; background: #161616; }
  .left { border-right: 1px solid #2a2a2a; }
  .right { border-left: 1px solid #2a2a2a; }
  main { display: flex; flex-direction: column; min-width: 0; background: #0c0c0c; }
  .canvas-wrap { flex: 1; min-height: 0; padding: 0.75rem; }
  canvas { width: 100%; height: 100%; display: block; }
  .bar { display: flex; gap: 0.6rem; align-items: center; padding: 0.4rem 0.75rem; border-top: 1px solid #2a2a2a; font-size: 0.85em; }
  .file { color: #888; }
  .stats { margin-left: auto; color: #8a8; font-variant-numeric: tabular-nums; }
  .error { color: #f77; padding: 0 0.75rem; }
</style>
