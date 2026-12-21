<script lang="ts">
  // The image picker of Sprites and Picture layers (inside a popover), in the
  // Add gallery's style: a fixed header with a search and Import… (the user's
  // own image), then the built-in sprite library by category, as thumbnails.
  // Picking a sprite copies it into the project's assets (spriteLibrary.ts).
  import { tick } from "svelte";
  import { displayName } from "../files/assets";
  import { librarySections, librarySprites, thumbnailSrc, type LibrarySprite } from "../files/spriteLibrary";
  import Icon from "../ui/Icon.svelte";

  let { current = "", onpick, onimport }: {
    /** The layer's image now (an asset file name), to mark a sprite picked before. */
    current?: string;
    onpick: (s: LibrarySprite) => void;
    onimport: () => void;
  } = $props();

  let sprites = $state<LibrarySprite[]>([]);
  let failed = $state("");
  let query = $state("");
  librarySprites().then((s) => (sprites = s), (e) => (failed = e instanceof Error ? e.message : String(e)));

  const sections = $derived(librarySections(sprites, query));
  const items = $derived(sections.flatMap((s) => s.sprites));
  /** A copy of a library sprite is named after its file ("sheep-1a2b3c4d.png" shows as "sheep.png"). */
  const currentFile = $derived(current ? displayName(current) : "");
  const isCurrent = (s: LibrarySprite) => currentFile !== "" && s.file.split("/").pop() === currentFile;

  let active = $state(0);
  $effect(() => { void query; active = 0; });
  const columns = 5;
  const itemId = (s: LibrarySprite) => `sprite-${s.id}`;

  let searchField = $state<HTMLInputElement>();
  function clearSearch() { query = ""; searchField?.focus(); }

  function keydown(e: KeyboardEvent) {
    const n = items.length;
    if (!n) return;
    const step = ({ ArrowDown: columns, ArrowUp: -columns, ...(query === "" ? { ArrowRight: 1, ArrowLeft: -1 } : {}) } as Record<string, number>)[e.key];
    if (step) {
      e.preventDefault();
      active = Math.max(0, Math.min(active + step, n - 1));
      void tick().then(() => document.getElementById(itemId(items[active]))?.scrollIntoView({ block: "nearest" }));
    } else if (e.key === "Enter") {
      e.preventDefault();
      if (items[active]) onpick(items[active]);
    }
  }
</script>

<div class="picker">
  <div class="head">
    <label class="search">
      <Icon name="search" size={13} />
      <input bind:this={searchField} type="text" role="combobox" aria-expanded="true" aria-controls="sprite-list" aria-autocomplete="list"
        aria-activedescendant={items[active] ? itemId(items[active]) : undefined} aria-label="Search the sprite library"
        placeholder="Search sprites, such as sheep or star" bind:value={query} onkeydown={keydown} />
    </label>
    <button class="btn" onclick={onimport} title="Use an image of your own (PNG, JPEG, WebP or SVG), copied into the project">Import…</button>
  </div>

  <div class="scroll" id="sprite-list" role="listbox" aria-label="Sprite library">
    {#each sections as s (s.id)}
      <section role="group" aria-labelledby={`sprite-h-${s.id}`}>
        <h3 id={`sprite-h-${s.id}`}>{s.title}</h3>
        <div class="grid">
          {#each s.sprites as sp (sp.id)}
            {@const i = items.indexOf(sp)}
            <div class="tile" id={itemId(sp)} role="option" aria-selected={i === active} tabindex="-1"
              class:active={i === active} class:current={isCurrent(sp)} title={sp.name}
              onpointerenter={() => (active = i)} onclick={() => onpick(sp)} onkeydown={() => {}}>
              <span class="pic" class:wide={sp.fit === "fill"}>{#await thumbnailSrc(sp) then src}<img {src} alt="" draggable="false" />{/await}</span>
              <span class="name">{sp.name}</span>
            </div>
          {/each}
        </div>
      </section>
    {/each}
    {#if failed}
      <p class="none">{failed}</p>
    {:else if sprites.length && !items.length}
      <div class="none">
        <p>No sprites match “{query}”.</p>
        <button class="btn" onclick={clearSearch}>Clear search</button>
      </div>
    {/if}
  </div>
  <p class="caption foot">Free to use, in anything you make. Picking one copies it into this project.</p>
</div>

<style>
  /* As the Add gallery: a fixed height, so the header stays put while results filter. */
  .picker { width: 612px; display: flex; flex-direction: column; gap: 10px;
    height: min(560px, calc(var(--bits-popover-content-available-height, 80vh) - 28px)); }
  .head { display: flex; gap: 8px; align-items: center; flex: none; }
  .search { flex: 1; display: flex; align-items: center; gap: 6px; height: 28px; padding: 0 8px; border-radius: var(--radius);
    background: #15171a; border: 1px solid var(--line); color: var(--text-2); }
  .search:focus-within { border-color: var(--blue); }
  .search input { flex: 1; height: 100%; border: none; background: none; padding: 0; min-width: 0; }
  .search input:focus, .search input:focus-visible { border: none; outline: none; }
  .search input::placeholder { color: #8d9299; }

  .scroll { position: relative; overflow-y: auto; min-height: 0; flex: 1; margin: 0 -14px; padding: 0 14px 4px; scrollbar-width: thin; }
  section + section { margin-top: 14px; }
  h3 { position: sticky; top: 0; z-index: 3; margin: 0 -14px 4px; padding: 6px 14px 6px; font-size: 12px; font-weight: 600; color: var(--text-2);
    background: #26292ef5; }
  .grid { display: grid; grid-template-columns: repeat(5, 1fr); gap: 10px 8px; }

  .tile { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
  .pic { aspect-ratio: 1; border-radius: 6px; background: #0c0d0f; box-shadow: 0 0 0 1px #ffffff1f inset;
    display: flex; align-items: center; justify-content: center; padding: 10px; transition: box-shadow 120ms ease-out; }
  .pic img { max-width: 100%; max-height: 100%; object-fit: contain; display: block; }
  /* Full-frame artwork fills its tile edge to edge, as it fills the frame. */
  .pic.wide { padding: 0; overflow: hidden; }
  .pic.wide img { width: 100%; height: 100%; max-width: none; object-fit: cover; }
  .tile.active .pic { box-shadow: 0 0 0 2px var(--blue); }
  .tile.current .pic { box-shadow: 0 0 0 2px var(--light-gold); }
  .tile.current.active .pic { box-shadow: 0 0 0 2px var(--light-gold), 0 0 0 4px var(--blue); }
  .name { font-size: 12px; color: var(--text); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .none { margin: 18px 0 6px; display: flex; flex-direction: column; align-items: center; gap: 10px; color: var(--text-2); }
  .none p { margin: 0; }
  .foot { margin: 0; flex: none; }
  @media (prefers-reduced-motion: reduce) { .pic { transition: none; } }
</style>
