// The iPad's projects folder, through the iPad app's documents plugin
// (sundayloops-ipad: plugins/documents). On the iPad, projects live in the
// app's own folder, Documents/Projects (On My iPad › SundayLoops › Projects in
// the Files app). A project opened from anywhere else is copied in and worked
// on there; Export and Share put a copy out. The desktop never calls these.

import { invoke } from "@tauri-apps/api/core";

export type FolderProject = { path: string; name: string; modifiedMs: number };

/** The picker's copy of a project (in the app's temporary folder), moved into Projects. */
export const importProject = (path: string) => invoke<string>("plugin:documents|import", { path });

/** A free path in Projects for a project of this name ("Advent 2" if "Advent" is taken). */
export const projectPathFor = (name: string) => invoke<string>("plugin:documents|project_path", { name });

/** The projects in the folder, most recently changed first. */
export const listProjects = () => invoke<FolderProject[]>("plugin:documents|list_projects");

/** The system's Save to Files picker, for a copy of a saved project. True if it was saved. */
export const exportFile = async (path: string) => (await invoke<{ saved: boolean }>("plugin:documents|export", { path })).saved;

/** The share sheet for a saved project, pointing at `from` (a button's rectangle) if given. True if it was shared. */
export async function shareFile(path: string, from?: DOMRect) {
  const r = from ? { x: from.x, y: from.y, width: from.width, height: from.height } : {};
  return (await invoke<{ shared: boolean }>("plugin:documents|share", { path, ...r })).shared;
}
