<script lang="ts" module>
  // Line icons, 16 × 16, drawn for this app (no icon font or third-party set).
  const paths: Record<string, string> = {
    eye: "M1.5 8s2.4-4.5 6.5-4.5S14.5 8 14.5 8s-2.4 4.5-6.5 4.5S1.5 8 1.5 8z M8 10a2 2 0 1 0 0-4 2 2 0 0 0 0 4z",
    "eye-off": "M2 2l12 12 M6.6 3.7A6.6 6.6 0 0 1 8 3.5c4.1 0 6.5 4.5 6.5 4.5a11 11 0 0 1-1.9 2.4 M10.5 11.9A6.3 6.3 0 0 1 8 12.5C3.9 12.5 1.5 8 1.5 8a11.6 11.6 0 0 1 2.6-3.1 M6.6 6.6a2 2 0 0 0 2.8 2.8",
    lock: "M4 7.5h8v6H4z M5.5 7.5V5.5a2.5 2.5 0 0 1 5 0v2",
    unlock: "M4 7.5h8v6H4z M5.5 7.5V5.5a2.5 2.5 0 0 1 4.9-.7",
    plus: "M8 3v10 M3 8h10",
    undo: "M5 3.5L2.5 6 5 8.5 M2.5 6H10a3.5 3.5 0 0 1 0 7H6",
    redo: "M11 3.5L13.5 6 11 8.5 M13.5 6H6a3.5 3.5 0 0 0 0 7h4",
    save: "M3 2.5h7.5l2.5 2.5v8.5H3z M5.5 2.5v3h4v-3 M5.5 13.5v-4h5v4",
    more: "M4.6 8a1.1 1.1 0 1 1-2.2 0 1.1 1.1 0 0 1 2.2 0z M9.1 8a1.1 1.1 0 1 1-2.2 0 1.1 1.1 0 0 1 2.2 0z M13.6 8a1.1 1.1 0 1 1-2.2 0 1.1 1.1 0 0 1 2.2 0z",
    minus: "M3 8h10",
    trash: "M2.5 4.5h11 M6 4.5V3h4v1.5 M4 4.5l.7 9h6.6l.7-9 M6.7 7v4.5 M9.3 7v4.5",
    duplicate: "M5.5 5.5h8v8h-8z M10.5 5.5v-3h-8v8h3",
    play: "M4.5 3v10l8.5-5z",
    pause: "M4.5 3h2.5v10H4.5z M9 3h2.5v10H9z",
    dice: "M2.5 2.5h11v11h-11z M5.5 5.5h.01 M10.5 5.5h.01 M8 8h.01 M5.5 10.5h.01 M10.5 10.5h.01",
    grid: "M2.5 2.5h4.5v4.5H2.5z M9 2.5h4.5v4.5H9z M2.5 9h4.5v4.5H2.5z M9 9h4.5v4.5H9z",
    folder: "M1.5 4V13h13V5.5H8L6.5 3.5h-5z",
    file: "M3.5 1.5h6l3 3v10h-9z M9.5 1.5v3h3",
    chevron: "M6 3.5l4.5 4.5L6 12.5",
    "chevron-down": "M3.5 6l4.5 4.5L12.5 6",
    check: "M3 8.5l3.2 3L13 4.5",
    close: "M4 4l8 8 M12 4l-8 8",
    warning: "M8 1.8l6.7 11.7H1.3z M8 6.5v3.2 M8 11.6h.01",
    text: "M3 4.5V3h10v1.5 M8 3v10 M6 13h4",
    seam: "M1.5 8h5 M9.5 8h5 M8 2v12 M4.5 5.5L7 8l-2.5 2.5 M11.5 5.5L9 8l2.5 2.5",
    search: "M7 12a5 5 0 1 0 0-10 5 5 0 0 0 0 10z M10.6 10.6l3.4 3.4",
    zoom: "M7 12a5 5 0 1 0 0-10 5 5 0 0 0 0 10z M10.6 10.6l3.4 3.4 M7 4.8v4.4 M4.8 7h4.4",
    image: "M1.5 2.5h13v11h-13z M1.5 11l4-4 3.5 3.5 2-2 3.5 3.5 M11 5.5h.01",
    sparkle: "M8 1.5l1.6 4.9 4.9 1.6-4.9 1.6L8 14.5l-1.6-4.9L1.5 8l4.9-1.6z",
    grip: "M6 4h.01 M10 4h.01 M6 8h.01 M10 8h.01 M6 12h.01 M10 12h.01",
    info: "M8 14.5a6.5 6.5 0 1 0 0-13 6.5 6.5 0 0 0 0 13z M8 7.3v4 M8 4.8h.01",
    reset: "M3.2 9.5A5 5 0 1 0 4 4.3 M3.5 1.8v2.9h2.9",
    export: "M8 10V1.8 M5 4.5L8 1.5l3 3 M3.5 7.5v6.5h9V7.5",
  };
  export type IconName = keyof typeof paths;
</script>

<script lang="ts">
  let { name, size = 16, title }: { name: string; size?: number; title?: string } = $props();
</script>

<svg width={size} height={size} viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.35"
  stroke-linecap="round" stroke-linejoin="round" aria-hidden={title ? undefined : "true"} role={title ? "img" : undefined}>
  {#if title}<title>{title}</title>{/if}
  <path d={paths[name] ?? ""} fill={name === "play" || name === "pause" || name === "more" ? "currentColor" : "none"} />
</svg>

<style>
  svg { flex: none; display: block; }
</style>
