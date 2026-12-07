// Where the renderer and the image picker get a project's images: a folder
// on disk (through Tauri), or, in a plain browser, the spike's example
// projects over HTTP.

export interface AssetSource {
  /** Identifies the folder, for caching textures. */
  readonly key: string;
  /** The folder on disk, if there is one. */
  readonly folder?: string;
  load(name: string): Promise<Blob | null>;
  list(): Promise<string[]>;
}

export const tauri = () => "__TAURI_INTERNALS__" in window;

export function httpAssets(base: string, names: string[]): AssetSource {
  return {
    key: base,
    async load(name) { const r = await fetch(`${base}/${name}`); return r.ok ? r.blob() : null; },
    async list() { return names; },
  };
}

export async function folderAssets(folder: string): Promise<AssetSource> {
  const { invoke } = await import("@tauri-apps/api/core");
  return {
    key: folder, folder,
    async load(name) {
      try { return new Blob([await invoke<ArrayBuffer>("read_file", { path: `${folder}/${name}` })]); } catch { return null; }
    },
    list: () => invoke<string[]>("list_assets", { folder }),
  };
}

/** The original file name without the tag added on import, for display (ImageAssets.displayName). */
export function displayName(fileName: string): string {
  const dot = fileName.lastIndexOf(".");
  const ext = dot > 0 ? fileName.slice(dot + 1) : "";
  let stem = dot > 0 ? fileName.slice(0, dot) : fileName;
  const dash = stem.lastIndexOf("-");
  if (dash >= 0 && stem.length - dash === 9) stem = stem.slice(0, dash);
  return ext ? `${stem}.${ext}` : stem;
}
