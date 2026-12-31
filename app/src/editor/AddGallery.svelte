<script lang="ts">
  // The Add gallery (inside a popover): a picture of each layer type on the
  // design as it is, its name and a line on what it looks like, by category,
  // with a search. The tile under the pointer (or chosen with the arrow keys)
  // plays its motion. In background mode it lists the background types and
  // changes the background instead.
  import { touchInterface } from "../shell/platform";
  import { onDestroy, tick } from "svelte";
  import type { LayerType } from "../core/declarations";
  import type { Preset } from "../core/presets";
  import Icon from "../ui/Icon.svelte";
  import { alikeLayer, gallerySections, particleZoom, presetMatches, tileZoom, type Alone, type GalleryMode } from "./addGallery";
  import { galleryState } from "./galleryState.svelte";
  import type { AppState } from "./app.svelte";
  import { presetThumb } from "./thumbs";

  let { app, mode, onpicked }: { app: AppState; mode: GalleryMode; onpicked: () => void } = $props();

  const gallery = $derived(galleryState(app));
  const query = $derived(gallery.queries[mode]);
  const sections = $derived(gallerySections(mode, query));
  const presets = $derived(mode === "add" ? app.userPresets.filter((p) => p.kind === "layer" && presetMatches(p.name, query)) : []);
  const current = $derived(mode === "background" ? app.editor.project.layers[0]?.content.type.id : undefined);

  /** Every tile in order, for the arrow keys: a layer type, or one of the user's layer presets. */
  type Item = { kind: "type"; id: string } | { kind: "preset"; preset: Preset };
  const items = $derived<Item[]>([
    ...sections.flatMap((s) => s.types.map((t) => ({ kind: "type" as const, id: t.id }))),
    ...presets.map((p) => ({ kind: "preset" as const, preset: p })),
  ]);
  const itemId = (it: Item) => it.kind === "type" ? `gallery-${it.id}` : `gallery-preset-${it.preset.id}`;

  let active = $state(0);
  let scroller = $state<HTMLElement>();
  let liveCanvas = $state<HTMLCanvasElement>();
  /** Where the live tile is drawn (over the active tile's picture), once its first frame is showing. */
  let live = $state<{ top: number; left: number; width: number; height: number } | null>(null);
  let liveTimer = 0;

  const reduceMotion = typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches;
  /** Across the grid. */
  const columns = 3;

  $effect(() => { gallery.refresh(mode); });
  // A new search starts from its first result; the background picker starts on the current type.
  $effect(() => {
    void query;
    const i = query === "" && current ? items.findIndex((x) => x.kind === "type" && x.id === current) : -1;
    active = Math.max(i, 0);
  });
  // Each opening starts with no search (the gallery is made again each time its popover opens).
  onDestroy(() => { clearTimeout(liveTimer); void gallery.stop(); gallery.queries[mode] = ""; });

  let searchField = $state<HTMLInputElement>();
  function clearSearch() {
    gallery.queries[mode] = "";
    searchField?.focus();
  }

  /** What a tile shown on its own says, and why (on hover). */
  function aloneNote(t: LayerType, alone: Alone): { text: string; why: string } | null {
    if (alone === "faint") return { text: "Hard to see on your design",
      why: "With the palette's colours it barely shows on this design, so it's shown here on its own, in its own colours. After adding it, change its colours or the palette." };
    if (alone !== "alike") return null;
    const like = alikeLayer(app.editor.project, t);
    const has = !like ? "a layer like it" : like.content.type.id === t.id ? `a ${t.name} layer` : "particles";
    return { text: "Shown on its own", why: `Your design already has ${has}, so it's shown here on its own, where you can see it. Adding it puts it on top of your design.` };
  }

  /** Plays the active tile after a moment (not every tile the pointer crosses). */
  function playActive() {
    clearTimeout(liveTimer);
    live = null;
    void gallery.stop();
    const it = items[active];
    // Not on the iPad: without hover, a tap adds at once, so there's no moment to play in.
    if (!it || it.kind !== "type" || reduceMotion || touchInterface()) return;
    const id = it.id;
    liveTimer = window.setTimeout(() => {
      const thumb = document.getElementById(itemId(it))?.querySelector<HTMLElement>(".thumb");
      if (!thumb || !liveCanvas || !scroller) return;
      const box = { top: thumb.offsetTop, left: thumb.offsetLeft, width: thumb.offsetWidth, height: thumb.offsetHeight };
      void gallery.play(liveCanvas, mode, id, () => { if (items[active]?.kind === "type" && (items[active] as { id: string }).id === id) live = box; });
    }, 180);
  }

  function activate(i: number, scroll = false) {
    if (i === active && live) return;
    active = Math.max(0, Math.min(i, items.length - 1));
    playActive();
    if (scroll) void tick().then(() => document.getElementById(itemId(items[active]))?.scrollIntoView({ block: "nearest" }));
  }

  function pick(it: Item | undefined) {
    if (!it) return;
    if (it.kind === "type") gallery.pick(mode, it.id);
    else void app.addLayerPreset(it.preset);
    onpicked();
  }

  function keydown(e: KeyboardEvent) {
    const n = items.length;
    if (!n) return;
    // Up and down always move between tiles; left and right do too, unless there's a search to move through.
    const step = ({ ArrowDown: columns, ArrowUp: -columns, ...(query === "" ? { ArrowRight: 1, ArrowLeft: -1 } : {}) } as Record<string, number>)[e.key];
    if (step) {
      e.preventDefault();
      activate(Math.max(0, Math.min(active + step, n - 1)), true);
    } else if (e.key === "Enter") {
      e.preventDefault();
      pick(items[active]);
    }
  }
</script>

<div class="gallery">
  <label class="search">
    <Icon name="search" size={13} />
    <input bind:this={searchField} type="text" role="combobox" aria-expanded="true" aria-controls="gallery-list" aria-autocomplete="list"
      aria-activedescendant={items[active] ? itemId(items[active]) : undefined}
      aria-label={mode === "add" ? "Search layers" : "Search backgrounds"}
      placeholder={mode === "add" ? "Search layers, such as snow or candle" : "Search backgrounds"}
      value={query} oninput={(e) => (gallery.queries[mode] = e.currentTarget.value)} onkeydown={keydown} />
  </label>

  <div class="scroll" bind:this={scroller} id="gallery-list" role="listbox" aria-label={mode === "add" ? "Layers" : "Backgrounds"}>
    {#each sections as s (s.id)}
      <section role="group" aria-labelledby={`gallery-h-${s.id}`}>
        <h3 id={`gallery-h-${s.id}`}>{s.title}</h3>
        <div class="grid">
          {#each s.types as t (t.id)}
            {@const i = items.findIndex((x) => x.kind === "type" && x.id === t.id)}
            {@const tile = gallery.tile(mode, t.id)}
            {@const note = aloneNote(t, tile.alone)}
            <div class="tile" id={`gallery-${t.id}`} role="option" aria-selected={i === active} tabindex="-1"
              class:active={i === active} class:current={t.id === current}
              onpointerenter={() => activate(i)} onclick={() => pick(items[i])} onkeydown={() => {}}>
              <span class="thumb" class:pending={!tile.url}>{#if tile.url}<img src={tile.url} alt="" draggable="false" />{/if}
                {#if tileZoom(t, mode) !== 1}<span class="closer" title={`Shown ${particleZoom}× closer than in the frame, and bigger, so you can see the particles`}><Icon name="zoom" size={11} /></span>{/if}</span>
              <span class="name">{t.name}{#if t.id === current}<span class="now">Current</span>{/if}</span>
              <span class="cap">{t.caption}</span>
              {#if note}<span class="alone" class:faint={tile.alone === "faint"} title={note.why}>{note.text}</span>{/if}
            </div>
          {/each}
        </div>
      </section>
    {/each}
    {#if presets.length}
      <section role="group" aria-labelledby="gallery-h-presets">
        <h3 id="gallery-h-presets">Your layer presets</h3>
        <div class="grid">
          {#each presets as p (p.id)}
            {@const i = items.findIndex((x) => x.kind === "preset" && x.preset.id === p.id)}
            <div class="tile" id={`gallery-preset-${p.id}`} role="option" aria-selected={i === active} tabindex="-1" class:active={i === active}
              onpointerenter={() => activate(i)} onclick={() => pick(items[i])} onkeydown={() => {}}>
              <span class="thumb">{#await presetThumb(p) then url}{#if url}<img src={url} alt="" draggable="false" />{/if}{/await}</span>
              <span class="name">{p.name}</span>
              <span class="cap">Your layer preset</span>
            </div>
          {/each}
        </div>
      </section>
    {/if}
    {#if !items.length}
      <div class="none">
        <p>No {mode === "add" ? "layers" : "backgrounds"} match “{query}”.</p>
        <button class="btn" onclick={clearSearch}>Clear search</button>
      </div>
    {/if}
    <canvas class="live" bind:this={liveCanvas} width="384" height="216" aria-hidden="true" class:on={!!live}
      style:top={`${live?.top ?? 0}px`} style:left={`${live?.left ?? 0}px`} style:width={`${live?.width ?? 0}px`} style:height={`${live?.height ?? 0}px`}></canvas>
  </div>
</div>

<style>
  /* A fixed height, so the search field stays put while results filter. */
  .gallery { width: 612px; display: flex; flex-direction: column; gap: 10px;
    height: min(620px, calc(var(--bits-popover-content-available-height, 80vh) - 28px)); }
  .search { display: flex; align-items: center; gap: 6px; height: 28px; padding: 0 8px; border-radius: var(--radius);
    background: #15171a; border: 1px solid var(--line); color: var(--text-2); flex: none; }
  .search:focus-within { border-color: var(--blue); }
  .search input { flex: 1; height: 100%; border: none; background: none; padding: 0; min-width: 0; }
  .search input:focus, .search input:focus-visible { border: none; outline: none; }
  .search input::placeholder { color: #8d9299; }

  .scroll { position: relative; overflow-y: auto; min-height: 0; margin: 0 -14px -14px; padding: 0 14px 14px; scrollbar-width: thin; }
  section + section { margin-top: 14px; }
  /* The gap below keeps the stuck heading clear of the first row's rounded corners and ring. */
  h3 { position: sticky; top: 0; z-index: 3; margin: 0 -14px 4px; padding: 6px 14px 6px; font-size: 12px; font-weight: 600; color: var(--text-2);
    background: #26292ef5; }
  .grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 12px 10px; }

  .tile { display: flex; flex-direction: column; gap: 2px; padding: 0; border-radius: 7px; min-width: 0; }
  .tile .thumb { margin-bottom: 5px; transition: box-shadow 120ms ease-out; }
  .tile.active .thumb { box-shadow: 0 0 0 2px var(--blue); }
  .tile.current .thumb { box-shadow: 0 0 0 2px var(--light-gold); }
  .tile.current.active .thumb { box-shadow: 0 0 0 2px var(--light-gold), 0 0 0 4px var(--blue); }
  .pending { background: #0006; }
  .tile .thumb { position: relative; }
  /* Marks a tile shown closer than the frame (particles), over the picture and the live tile. */
  .closer { position: absolute; right: 5px; bottom: 5px; z-index: 2; display: flex; padding: 3px; border-radius: 4px;
    background: #000a; color: var(--text-2); }
  .name { font-size: 13px; font-weight: 500; color: var(--text); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .now { margin-left: 6px; font-size: 11.5px; color: var(--light-gold); font-weight: 400; }
  .cap { font-size: 12px; line-height: 1.3; color: var(--text-2);
    display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; }
  .alone { font-size: 11.5px; line-height: 1.3; color: var(--text-2); }
  .alone.faint { color: var(--warn); }
  .none { margin: 18px 0 6px; display: flex; flex-direction: column; align-items: center; gap: 10px; color: var(--text-2); }
  .none p { margin: 0; }

  /* The live tile sits exactly over the active tile's picture, shown once its first frame is drawn. */
  .live { position: absolute; z-index: 1; border-radius: 6px; pointer-events: none; opacity: 0; visibility: hidden;
    transition: opacity 140ms cubic-bezier(0.16, 1, 0.3, 1); }
  .live.on { opacity: 1; visibility: visible; }
  @media (prefers-reduced-motion: reduce) { .tile .thumb, .live { transition: none; } }
</style>
