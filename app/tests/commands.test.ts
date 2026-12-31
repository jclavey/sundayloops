// The iPad's commands (src/editor/commands.ts): which key presses run which command,
// and that a command that can't run now isn't run. Uses the real Editor; the rest of
// the app is the little the commands touch.
import { describe, expect, it, vi } from "vitest";
import { findType } from "../src/core/declarations";
import { newLayer, newProject } from "../src/core/project";
import { commandForKey, moreEntries } from "../src/editor/commands";
import { Editor } from "../src/editor/editor.svelte";
import type { AppState } from "../src/editor/app.svelte";

function setup() {
  const editor = new Editor(newProject("Test", [newLayer(findType("gradient")!, {}), newLayer(findType("snow")!, {})]));
  const doc = { newProject: vi.fn(), openDialog: vi.fn(), close: vi.fn(), save: vi.fn(), saveAs: vi.fn(), exportProject: vi.fn(), shareProject: vi.fn() };
  const app = { editor, doc, presets: null, previewHeight: 540, showFrameRate: false, showPresets: false, showExport: false, showRandomise: false } as unknown as AppState;
  const actions = { importImage: vi.fn(), shareFrom: () => undefined };
  const key = (code: string, mods: { shift?: boolean; alt?: boolean; ctrl?: boolean } = {}) =>
    ({ code, metaKey: !mods.ctrl, ctrlKey: !!mods.ctrl, shiftKey: !!mods.shift, altKey: !!mods.alt }) as KeyboardEvent;
  const press = (code: string, mods = {}) => { const run = commandForKey(app, actions, key(code, mods)); run?.(); return !!run; };
  return { editor, doc, app, actions, press };
}

describe("iPad commands", () => {
  it("runs the file commands from their keys, with Cmd or Ctrl", () => {
    const { doc, app, press } = setup();
    expect(press("KeyN")).toBe(true); expect(doc.newProject).toHaveBeenCalled();
    expect(press("KeyS")).toBe(true); expect(doc.save).toHaveBeenCalled();
    expect(press("KeyS", { shift: true })).toBe(true); expect(doc.saveAs).toHaveBeenCalled();
    expect(press("KeyO", { ctrl: true })).toBe(true); expect(doc.openDialog).toHaveBeenCalled();
    expect(press("KeyW")).toBe(true); expect(doc.close).toHaveBeenCalled();
    expect(press("KeyN", { shift: true })).toBe(true); expect(app.showPresets).toBe(true);
    expect(press("KeyE")).toBe(true); expect(app.showExport).toBe(true);
    expect(press("KeyR", { alt: true })).toBe(true); expect(app.showRandomise).toBe(true);
  });

  it("leaves keys alone that aren't commands, or have no modifier", () => {
    const { press, app, actions } = setup();
    expect(press("KeyQ")).toBe(false);
    expect(press("KeyR")).toBe(false);   // reload: not a command
    expect(commandForKey(app, actions, { code: "KeyS", metaKey: false, ctrlKey: false, shiftKey: false, altKey: false } as KeyboardEvent)).toBeUndefined();
  });

  it("doesn't run what can't run now: undo with nothing to undo, duplicating the background", () => {
    const { editor, press } = setup();
    expect(press("KeyZ")).toBe(false);
    editor.selected = editor.project.layers[0].id;   // the background
    expect(press("KeyD")).toBe(false);
    expect(press("Backspace")).toBe(false);
    expect(press("BracketRight")).toBe(false);
  });

  it("edits layers from their keys, each one undo step", () => {
    const { editor, press } = setup();
    const snow = editor.project.layers[1].id;
    editor.selected = snow;
    expect(press("KeyD")).toBe(true);
    expect(editor.project.layers.length).toBe(3);
    expect(press("KeyH", { shift: true })).toBe(true);
    expect(editor.layer!.isVisible).toBe(false);
    expect(press("KeyZ")).toBe(true);
    expect(editor.layer!.isVisible).toBe(true);
    expect(press("KeyZ", { shift: true })).toBe(true);
    expect(editor.layer!.isVisible).toBe(false);
  });

  it("puts the same commands in the ⋯ menu, with their shortcuts", () => {
    const { app, actions } = setup();
    const labels = moreEntries(app, actions).flatMap((e) => ("label" in e ? [e.label] : []));
    expect(labels).toEqual(expect.arrayContaining(["Undo", "Redo", "New", "Open…", "Close Project", "Save", "Save As…", "Save to Files…", "Share Project…", "Import Image…", "Preview Size", "SundayLoops Guides"]));
    const save = moreEntries(app, actions).find((e) => "label" in e && e.label === "Save");
    expect(save && "shortcut" in save && save.shortcut).toBeTruthy();
    const preset = moreEntries(app, actions).find((e) => "label" in e && e.label === "Save Project as Preset…");
    expect(preset && "disabled" in preset && preset.disabled).toBe(true);   // no presets store
  });
});
