<script lang="ts">
  // The window (ContentView): the start screen until a project is open, then
  // the editor: toolbar, layer list, preview, inspector and transport bar.
  // Also runs check mode's scripted editor, files and export runs.
  import { onMount } from "svelte";
  import { findType } from "./core/declarations";
  import { newLayer, newProject } from "./core/project";
  import { AppState } from "./editor/app.svelte";
  import Banner from "./editor/Banner.svelte";
  import { dragTest } from "./editor/dragtest";
  import { randomSeed } from "./editor/editor.svelte";
  import ExportSheet from "./editor/ExportSheet.svelte";
  import Inspector from "./editor/Inspector.svelte";
  import LayerList from "./editor/LayerList.svelte";
  import { installMenus } from "./editor/menus.svelte";
  import { isIPad, layoutFor, touchInterface, videoExport } from "./shell/platform";
  import { commandForKey, type Actions } from "./editor/commands";
  import UpdateNotes from "./editor/UpdateNotes.svelte";
  import NamePrompt from "./editor/NamePrompt.svelte";
  import ImageSource from "./editor/ImageSource.svelte";
  import ConnectSheet from "./editor/ConnectSheet.svelte";
  import PresetGallery from "./editor/PresetGallery.svelte";
  import PositionOverlay from "./editor/PositionOverlay.svelte";
  import SampleLyrics from "./editor/SampleLyrics.svelte";
  import StartScreen from "./editor/StartScreen.svelte";
  import Toolbar from "./editor/Toolbar.svelte";
  import TransportBar from "./editor/TransportBar.svelte";
  import type { RateControl } from "./export/rate";
  import { summary, type ExportReport } from "./export/verify";
  import { tauri } from "./files/assets";
  import { Document, stem } from "./files/document.svelte";
  import { NoGraphicsError, NoWebGPUError, onGpuTrouble, Renderer } from "./render/renderer";
  import { drawProblem, gpuLostProblem, gpuMemoryProblem, unrecognised, type Problem } from "./editor/errors";
  import GraphicsUnavailable from "./editor/GraphicsUnavailable.svelte";
  import { Preview, type PreviewStats } from "./render/preview";

  /** Scripted drags to run and save, then quit (SUNDAYLOOPS_RUN=editor). */
  let { autoTests = [] as { test: string; height: number }[], fileCheck = "", exportCheck = "", save = async (_n: string, _d: unknown) => {}, done = () => {} } = $props();

  const app = new AppState(newProject("Untitled", [newLayer(findType("gradient")!, { followingPalette: true })]));
  const editor = app.editor;
  let canvas: HTMLCanvasElement;
  let wrap: HTMLElement;
  let wrapSize = $state({ width: 0, height: 0 });
  let stats = $state<PreviewStats | null>(null);
  let dropping = $state(false);

  // The layout: three columns on the desktop; on the iPad, by the window's shape (platform.ts).
  // On touch, the page's own size: the window's inner size shrinks when the iPad's keyboard
  // opens, which would change the layout (portrait to landscape) under the field being typed in.
  const viewSize = () => touchInterface()
    ? { w: document.documentElement.clientWidth, h: document.documentElement.clientHeight }
    : { w: window.innerWidth, h: window.innerHeight };
  let winWidth = $state(viewSize().w), winHeight = $state(viewSize().h);
  function resized() { ({ w: winWidth, h: winHeight } = viewSize()); }
  const layout = $derived(layoutFor(winWidth, winHeight));
  let columns: HTMLElement;
  let columnsSize = $state({ width: 0, height: 0 });
  /** The iPad's layer list: narrow shows names only. */
  const listWidth = $derived(layout === "wide" ? 214 : app.layerListNarrow ? 196 : 256);
  /** The iPad's preview row: the picture as wide as its space allows, leaving the inspector
   *  at least this tall (its sections side by side in landscape, so it needs less there). */
  const inspectorMin = { landscape: 300, portrait: 360 };
  let transportHeight = $state(44);
  const previewRow = $derived.by(() => {
    if (layout === "wide") return 0;
    const width = columnsSize.width - (layout === "landscape" ? listWidth : 0);
    const fit = Math.round((width - 24) * 9 / 16) + 24;    // the canvas's 12 px margin round a 16:9 picture
    return Math.max(160, Math.min(fit, columnsSize.height - transportHeight - inspectorMin[layout]));
  });

  /** PSNR in brief, for check mode's results. */
  function psnrFigures(r: ExportReport) {
    const p = r.psnr, keys = new Set(r.keyframes), mean = (a: number[]) => a.reduce((x, y) => x + y, 0) / Math.max(a.length, 1);
    return { mean: mean(p), min: Math.min(...p), max: Math.max(...p), keyframes: mean(p.filter((_, i) => keys.has(i))),
      others: mean(p.filter((_, i) => !keys.has(i))), pulse: p[0] - p[p.length - 1] };
  }

  /** Into the selected layer's first image setting, or else as a new Picture layer. */
  async function useImage(src?: string) {
    const doc = app.doc;
    if (!doc || !doc.hasSession) return;
    const l = editor.layer, spec = l && !l.isLocked ? l.content.type.params.find((p) => p.type.kind === "image") : undefined;
    const name = await doc.importImage(src);
    if (!name) return;
    if (l && spec) { editor.endEdit(); editor.setSetting(l.id, spec.id, name, "Image"); editor.endEdit(); return; }
    const picture = findType("picture")!;
    const layer = newLayer(picture, { followingPalette: true, seed: randomSeed(), name: src ? stem(src).replace(/\.[^.]*$/, "") : picture.name });
    const imageId = picture.params.find((p) => p.type.kind === "image")!.id;
    editor.addLayer({ ...layer, content: { ...layer.content, params: { ...layer.content.params, [imageId]: name } } }, "Add Picture");
  }

  /** For the iPad's commands (commands.ts): the toolbar's ⋯ menu and keyboard shortcuts. */
  const actions: Actions = { importImage: () => void useImage(), shareFrom: () => document.getElementById("more-menu")?.getBoundingClientRect() };

  /** Files dropped on the window: a project opens; an image goes into the design. */
  async function dropped(paths: string[]) {
    const project = paths.find((p) => /\.(sundayloop|json)$/i.test(p));
    if (project) { await app.doc?.open(project); return; }
    for (const p of paths) await useImage(p);
  }

  onMount(() => {
    let stopped = false;
    const unlisten: (() => void)[] = [];
    const resize = new ResizeObserver(() => {
      wrapSize = { width: wrap.clientWidth, height: wrap.clientHeight };
      columnsSize = { width: columns.clientWidth, height: columns.clientHeight };
    });
    resize.observe(wrap);
    resize.observe(columns);
    /** The preview on its own GPU device: at launch, and again after the GPU loses it (Restart Preview). */
    async function startPreview() {
      const renderer = await Renderer.create();
      const preview = await Preview.create(canvas, renderer);
      if (stopped) { preview.stop(); return; }
      app.preview?.stop();
      app.preview = preview;
      preview.height = app.previewHeight;
      preview.onStats = (s) => (stats = s);
      // Scenes go straight to the renderer, not through Svelte.
      editor.sink = (scene, t, opened) => {
        preview.duration = scene.duration;
        renderer.setScene(scene, editor.assets).then(() => preview.changeApplied(t, opened),
          (e) => { if (!renderer.lost) app.error = drawProblem(e, (id) => findType(id)?.name ?? id); });
      };
    }
    async function restartPreview() {
      app.error = null;
      try {
        await startPreview();
        editor.resend();
      } catch (e) {
        app.error = problemFromStart(e);
      }
    }
    // The GPU lost its device (a driver reset, sleep) or ran out of memory: say so, with a way back.
    unlisten.push(onGpuTrouble((t) => {
      app.error = t.kind === "lost" ? gpuLostProblem(t.detail, { label: "Restart Preview", run: () => void restartPreview() }) : gpuMemoryProblem(t.detail);
    }));
    (async () => {
      try {
        await startPreview();
        if (stopped) return;
        if (tauri() && !autoTests.length) {
          await app.startStores();
          const doc = new Document(editor, app.palettes!);
          doc.checkForUpdates = () => void app.updates.check(false);
          doc.holdPreview = (reason) => app.preview?.hold(reason) ?? (() => {});
          doc.askName = (title, detail, value) => new Promise((resolve) => {
            app.prompt = { title, detail, value, done: (name) => resolve(name), cancelled: () => resolve(null) };
          });
          app.doc = doc;
          // The iPad has no menu bar (Tauri's menus don't exist on iOS).
          if (!isIPad()) await installMenus(app, { importImage: () => void useImage() });
          const { getCurrentWindow } = await import("@tauri-apps/api/window");
          const { listen } = await import("@tauri-apps/api/event");
          const { invoke } = await import("@tauri-apps/api/core");
          const win = getCurrentWindow();
          // Offer to save an untitled project with changes, then close (or don't, if cancelled).
          await win.onCloseRequested(async (e) => { if (!(await doc.confirmClose())) e.preventDefault(); });
          // Quitting from outside the window (the Dock): the app asks first, as for the close button.
          unlisten.push(await listen("quit-requested", async () => { if (await doc.confirmClose()) await invoke("quit"); }));
          unlisten.push(await listen<string[]>("files-dropped", (e) => { dropping = false; void dropped(e.payload); }));
          unlisten.push(await win.onDragDropEvent((e) => { dropping = e.payload.type === "enter" || e.payload.type === "over"; }));
          await doc.start();
          hideSplash();
          // Files opened from Finder or Explorer: those that started the app, then any later (shipping.rs).
          unlisten.push(await listen<string[]>("files-opened", (e) => void dropped(e.payload)));
          const opened = await invoke<string[]>("take_opened_files");
          if (opened.length) await dropped(opened);
          // AI assistant control: the relay (SundayLoops --mcp) connects once this listens.
          // Not on the iPad, where Claude Code doesn't run.
          if (!isIPad()) {
            const { startAssistant } = await import("./assistant/appHost");
            app.assistantError = (await startAssistant(app)) ?? "";
          }
          if (fileCheck) {
            const { checkFiles } = await import("./files/filecheck");
            await save("files.json", await checkFiles(doc, editor, fileCheck));
            done();
          }
          if (exportCheck) await runExportCheck(doc);
          // A quiet look for a newer release (not in check runs, or a developer's build).
          if (!fileCheck && !exportCheck) void app.updates.check(true);
        } else {
          await editor.open("projects/heavy.json");
        }
        if (autoTests.length) {
          for (const { test, height } of autoTests) await save(`editor-${test}-${height}.json`, await dragTest(editor, app.preview!, test, height));
          done();
        }
      } catch (e) { console.error(e); app.error = problemFromStart(e); }
      hideSplash();
    })();
    return () => { stopped = true; resize.disconnect(); unlisten.forEach((u) => u()); app.preview?.stop(); };
  });

  /** The iPad's logo screen (index.html), once the app knows what to show. */
  function hideSplash() {
    const s = document.getElementById("splash");
    if (!s || s.style.display === "none") return;
    s.style.opacity = "0";
    setTimeout(() => s.remove(), 300);
  }

  /** Graphics SundayLoops can't use at all take the whole window; anything else is a banner. */
  let unavailable = $state<{ problem: Problem; noWebGPU: boolean } | null>(null);
  function problemFromStart(e: unknown): Problem | null {
    if (e instanceof NoWebGPUError || e instanceof NoGraphicsError) {
      unavailable = { problem: { text: "", details: `${e.name}: ${e.message}` }, noWebGPU: e instanceof NoWebGPUError };
      return null;
    }
    return unrecognised("Starting SundayLoops", e);
  }

  // SUNDAYLOOPS_RUN=export SUNDAYLOOPS_ARGS=out=<folder>&projects=<path>,<path>
  //   &quality=standard,high,maximum (each; default the project's) &psnr=1 (compare every frame with a render)
  //   &qps=8,12,16 or &bitrates=10,20 (Mbps at the project's size: fixed, one pass, for calibration)
  //   &res=p1080 &fps=60 (override the project's) &banding=0,300 (frames; implies psnr) &keep=0 (delete each mp4 after checking)
  async function runExportCheck(doc: Document) {
    const q = new URLSearchParams(exportCheck);
    const list = (k: string) => (q.get(k) ?? "").split(",").filter(Boolean);
    const results: Record<string, unknown> = {};
    const { invoke } = await import("@tauri-apps/api/core");
    const { decodeProject } = await import("./core/file");
    const { folderAssets } = await import("./files/assets");
    const { bitrateGrain, qpGrain } = await import("./export/rate");
    const { encoderTakesQP } = await import("./export/export");
    doc.hasSession = true;
    for (const path of list("projects")) {
      // Straight into the editor, not through the document: no save prompts, and the untitled autosave is left alone.
      const { json, assets } = await invoke<{ json: string; assets: string }>("read_project", { path });
      const name = path.split(/[\\/]/).pop()!.replace(/\.(json|sundayloop)$/i, "");
      editor.load(decodeProject(json), name, await folderAssets(assets));
      const base = editor.project;
      const exp = { ...base.export, ...(q.get("res") ? { resolution: q.get("res") as typeof base.export.resolution } : {}),
        ...(q.get("fps") ? { fps: +q.get("fps")! } : {}) };
      type Variant = { tag: string; quality?: typeof exp.quality; rate?: RateControl };
      const variants: Variant[] = list("quality").length ? list("quality").map((ql) => ({ tag: ql, quality: ql as typeof exp.quality }))
        : list("qps").length ? list("qps").map((v) => ({ tag: `qp${v}`, rate: { kind: "qp", qp: +v, grain: qpGrain } as RateControl }))
        : list("bitrates").length ? list("bitrates").map((v) => ({ tag: `${v}mbps`, rate: { kind: "bitrate", ask: +v * 1e6, grain: bitrateGrain } as RateControl }))
        : [{ tag: "" }];
      for (const vt of variants) {
        const project = { ...base, export: { ...exp, ...(vt.quality ? { quality: vt.quality } : {}) } };
        const key = vt.tag ? `${name}-${vt.tag}` : name;
        if (vt.rate?.kind === "qp" && !(await encoderTakesQP(project))) { results[key] = { error: "This encoder doesn't take a QP" }; continue; }
        const bandingFrames = list("banding").map(Number);
        const r = await app.exporter.run(`${q.get("out")}/${key}.mp4`, { rate: vt.rate, psnr: !!q.get("psnr") || bandingFrames.length > 0, bandingFrames, project });
        if (r && q.get("keep") === "0") await invoke("trash_file", { path: `${q.get("out")}/${key}.mp4`, permanently: true }).catch(() => {});
        results[key] = r ? { ...r.result, file: undefined, export: project.export, check: r.verdict, checkError: r.checkError, checkSeconds: r.checkSeconds,
          summary: r.report ? summary(r.report) : "", steps: undefined,
          report: r.report ? { ...r.report, frameBytes: undefined, steps: undefined, psnr: undefined } : null,
          psnr: r.report?.psnr.length ? psnrFigures(r.report) : null } : { error: app.exporter.error ? `${app.exporter.error.text} (${app.exporter.error.details})` : "cancelled" };
        await save("export.json", results);
      }
    }
    await save("export.json", results);
    done();
  }

  // Read the state first: an effect that reads nothing before the preview exists never runs again.
  $effect(() => { const h = app.previewHeight; if (app.preview) app.preview.height = h; });
  // The preview draws nothing while the start screen shows.
  $effect(() => {
    const on = app.hasSession, preview = app.preview;
    if (!preview || on) return;
    return preview.hold("");
  });
  // A new loop length keeps the play position's phase.
  $effect(() => { const d = editor.plan.duration; app.preview?.setPlaying(app.playing, d); });

  const isEditable = (t: EventTarget | null) => t instanceof HTMLElement && (t.isContentEditable || t instanceof HTMLTextAreaElement || t instanceof HTMLSelectElement
    || (t instanceof HTMLInputElement && !["range", "checkbox", "color", "button"].includes(t.type)));

  function keydown(e: KeyboardEvent) {
    // The iPad has no menu bar to take shortcuts: the page does (but ⌘Z in a text field is the field's).
    if (isIPad() && app.doc && !document.querySelector("[role=dialog]") && !(e.code === "KeyZ" && isEditable(e.target))) {
      const run = commandForKey(app, actions, e);
      if (run) { e.preventDefault(); run(); return; }
    }
    if (!app.hasSession || document.querySelector("[role=dialog]")) return;
    // Space plays and pauses, unless typing.
    if (e.key === " " && !isEditable(e.target) && !e.metaKey && !e.ctrlKey) { e.preventDefault(); app.togglePlay(); return; }
    // Delete removes the selected layer from the list (⌘⌫ is the menu's).
    if ((e.key === "Backspace" || e.key === "Delete") && !e.metaKey && !e.ctrlKey && (e.target as Element)?.closest?.("[aria-label=Layers]")) {
      e.preventDefault(); editor.remove(); return;
    }
    if ("__TAURI_INTERNALS__" in window) return;    // the native menus have the rest
    const mod = e.metaKey || e.ctrlKey;
    if (mod && e.key.toLowerCase() === "z") { e.preventDefault(); if (e.shiftKey) editor.redo(); else editor.undo(); }
  }
</script>

<svelte:window onkeydown={keydown} onresize={resized} />

<div class="window">
  {#if app.gpuWarning}<Banner text={app.gpuWarning} />{/if}
  {#if unavailable}<GraphicsUnavailable problem={unavailable.problem} noWebGPU={unavailable.noWebGPU} />{/if}
  {#if app.banner}<Banner problem={app.banner} dismiss={() => app.dismissBanner()} />{/if}
  {#if app.updates.problem}<Banner problem={app.updates.problem} dismiss={() => (app.updates.problem = null)} />{/if}
  {#if app.updates.text}
    <Banner text={app.updates.text} icon="info" info
      more={app.updates.hasNotes && !app.updates.installing ? { label: "What’s New", run: () => (app.updates.showNotes = true) } : undefined}
      action={{ label: "Restart to Update", run: () => void app.updates.install(app.doc ?? null), disabled: app.updates.installing }}
      dismiss={app.updates.installing ? undefined : () => (app.updates.dismissed = true)} />
  {/if}
  {#if app.notice}<Banner text={app.notice} icon="info" info dismiss={() => (app.notice = "")} />{/if}
  {#if app.updates.note}<Banner text={app.updates.note} icon="info" info dismiss={() => (app.updates.note = "")} />{/if}
  <div class="editor" class:away={!app.hasSession}>
    <Toolbar {app} {actions} />
    <div class="columns {layout}" bind:this={columns} style:--list="{listWidth}px" style:--preview="{previewRow}px">
      <aside class="left"><LayerList {app} narrowable={layout !== "wide"} /></aside>
      <main>
        <div class="canvas-wrap" bind:this={wrap}>
          <canvas bind:this={canvas}></canvas>
          {#if app.showLyrics}
            <SampleLyrics area={editor.project.grade.textSafe} font={app.lyricsFont} width={wrapSize.width} height={wrapSize.height} />
          {/if}
          <PositionOverlay {app} width={wrapSize.width} height={wrapSize.height} />
        </div>
      </main>
      <aside class="right"><Inspector {app} sideBySide={layout === "landscape"} /></aside>
      <div class="transport" bind:clientHeight={transportHeight}><TransportBar {app} {stats} /></div>
    </div>
  </div>
  {#if !app.hasSession && app.doc}<div class="start"><StartScreen {app} /></div>{/if}
  {#if dropping}<div class="drop" aria-hidden="true"><span>{app.hasSession ? "Drop an image to add it, or a project to open it" : "Drop a project to open it"}</span></div>{/if}
</div>

<PresetGallery {app} />
{#if videoExport()}<ExportSheet {app} />{/if}
<NamePrompt {app} />
<UpdateNotes {app} />
<ConnectSheet {app} />
{#if isIPad()}<ImageSource />{/if}

<style>
  .window { display: flex; flex-direction: column; height: 100vh; overflow: hidden; position: relative; }
  /* The iPad: the body is the screen less its safe areas (app.css). */
  :global(.touch) .window { height: 100%; }
  .editor { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .editor.away { visibility: hidden; }
  .start { position: absolute; inset: 0; top: auto; height: 100%; }
  /* One row, exactly the space left: without it the row grows to fit its content (the canvas's
     own pixel size is part of that, at the display's scale), and the transport bar falls off the bottom. */
  .columns { flex: 1; min-height: 0; display: grid; grid-template-columns: 214px minmax(0, 1fr) 296px; grid-template-rows: minmax(0, 1fr) auto;
    grid-template-areas: "list preview inspector" "transport transport transport"; }
  /* The iPad, landscape: the layer list down the left; the preview, transport and inspector stacked on the right. */
  .columns.landscape { grid-template-columns: var(--list) minmax(0, 1fr); grid-template-rows: var(--preview) auto minmax(0, 1fr);
    grid-template-areas: "list preview" "list transport" "list inspector"; }
  /* The iPad, portrait: the preview and transport across the top; the layer list and inspector side by side below. */
  .columns.portrait { grid-template-columns: var(--list) minmax(0, 1fr); grid-template-rows: var(--preview) auto minmax(0, 1fr);
    grid-template-areas: "preview preview" "transport transport" "list inspector"; }
  aside { min-height: 0; min-width: 0; background: var(--panel); }
  .left { grid-area: list; border-right: 1px solid #0006; }
  .right { grid-area: inspector; border-left: 1px solid #0006; }
  .landscape .right { border-left: none; }
  .portrait .left { border-top: 1px solid #0006; }
  .landscape .right, .portrait .right { border-top: 1px solid #0006; }
  .transport { grid-area: transport; min-width: 0; }
  main { grid-area: preview; min-width: 0; min-height: 0; background: #000; display: flex; }
  /* The canvas is out of the flow, so its drawing-buffer size never feeds back into the layout. */
  .canvas-wrap { flex: 1; min-height: 0; position: relative; margin: 12px; overflow: hidden; }
  canvas { position: absolute; inset: 0; width: 100%; height: 100%; display: block; }
  .drop { position: absolute; inset: 8px; border: 2px dashed var(--blue); border-radius: 12px; background: #355979aa; z-index: 20;
    display: flex; align-items: center; justify-content: center; pointer-events: none; font-size: 15px; font-weight: 600; }
</style>
