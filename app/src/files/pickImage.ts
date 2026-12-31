// Choosing an image to import (Import Image…, an image setting's Choose…, the sprite
// picker's Import…, a palette from an image). The iPad has two pickers, Photos and Files,
// so it asks which first (ImageSource.svelte); the desktop has one.

import { invoke } from "@tauri-apps/api/core";
import { isIPad } from "../shell/platform";

export type ImageSource = "photos" | "files";

let askSource: () => Promise<ImageSource | null> = async () => "photos";
/** How the iPad asks (set by ImageSource.svelte). */
export function setImageSourceAsker(ask: () => Promise<ImageSource | null>) { askSource = ask; }

/** The picked image's path, or null if cancelled. */
export async function pickImage(): Promise<string | null> {
  if (!isIPad()) return invoke<string | null>("pick_image");
  const from = await askSource();
  return from ? invoke<string | null>("pick_image", { from }) : null;
}
