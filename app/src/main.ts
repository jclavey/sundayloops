import { mount } from "svelte";
import "./app.css";
import EditorApp from "./EditorApp.svelte";
import CheckRunner from "./CheckRunner.svelte";
import { installAppFeel } from "./shell/appfeel";

// SUNDAYLOOPS_RUN chooses: the step 1 checks ("parity,loop,…"), the editor's
// scripted drags ("editor"), or (unset, or in a plain browser) the editor.
async function start() {
  const target = document.getElementById("app")!;
  installAppFeel();
  if (!("__TAURI_INTERNALS__" in window)) return mount(EditorApp, { target });
  const { invoke } = await import("@tauri-apps/api/core");
  const config = await invoke<{ run: string; args: string; quit: boolean }>("run_config");
  if (config.run && config.run !== "editor" && config.run !== "files" && config.run !== "export") return mount(CheckRunner, { target });
  const os = /Windows/.test(navigator.userAgent) ? "windows" : "mac";
  const heights = (new URLSearchParams(config.args).get("heights") ?? "540,1080").split(",").map(Number);
  const autoTests = config.run === "editor" ? heights.flatMap((height) => ["drag", "drag-colour", "restack"].map((test) => ({ test, height }))) : [];
  return mount(EditorApp, { target, props: {
    autoTests,
    exportCheck: config.run === "export" ? config.args : "",
    fileCheck: config.run === "files" ? (new URLSearchParams(config.args).get("dir") ?? "") : "",
    save: (name: string, data: unknown) => invoke("save_result", { name: `tauri-${os}-${name}`, contents: JSON.stringify(data, null, 1) }),
    done: () => { if (config.quit) void invoke("quit"); },
  } });
}
void start();
