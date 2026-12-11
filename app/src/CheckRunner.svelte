<script lang="ts">
  // Check mode's renderer checks (from the WebGPU spike: hash, parity with Metal, loop, speed), run in Tauri's
  // web view (WebKit on the Mac and iPad, WebView2 on Windows), so they can
  // be compared with the same checks in Safari and Chrome.
  import { invoke } from "@tauri-apps/api/core";
  import { onMount } from "svelte";
  // @ts-ignore: still the WebGPU spike's JavaScript.
  import * as T from "./checks/tests.js";
  import { runCorpus } from "./checks/corpus";
  import { gpuInfo, Renderer } from "./render/renderer";
  import { folderAssets } from "./files/assets";

  type RunConfig = { run: string; scenes: string; args: string; quit: boolean };

  let log = $state<string[]>([]);
  let canvas: HTMLCanvasElement;
  const say = (s: string) => { log.push(s); console.log(s); };

  const ua = navigator.userAgent;
  const os = /Windows/.test(ua) ? "windows" : /iPad|iPhone/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? "ipad" : "mac";
  const prefix = `tauri-${os}`;

  async function save(name: string, data: unknown) {
    await invoke("save_result", { name: `${prefix}-${name}`, contents: typeof data === "string" ? data : JSON.stringify(data, null, 1) });
  }

  async function runOne(test: string, sceneName: string, q: URLSearchParams) {
    say(`${test} (${sceneName})…`);
    let result: Record<string, unknown>;
    try {
      // The hash check needs no scene (and the interface kit's build has none).
      const scene = test === "hash" ? null : await T.loadScene(sceneName);
      // Parity's PNGs aren't saved here: the figures are what count.
      const noPost = async () => {};
      switch (test) {
        case "hash": result = await T.hashCheck(); break;
        case "parity": result = await T.parity(scene, noPost); break;
        case "loop": result = await T.loopCheck(scene); break;
        case "bench": result = await T.bench(scene, { batch: +(q.get("batch") ?? 240) }); break;
        case "readback": result = await T.readback(scene); break;
        case "preview": result = await T.preview(scene, canvas, {
          seconds: +(q.get("seconds") ?? 6), heights: (q.get("heights") ?? "360,540,720").split(",").map(Number) }); break;
        default: throw new Error(`unknown test ${test}`);
      }
    } catch (e) {
      result = { error: String(e), stack: (e as Error).stack };
    }
    result = { test, scene: sceneName, shell: prefix, userAgent: ua, at: new Date().toISOString(), ...result };
    const tag = q.get("tag") ? `-${q.get("tag")}` : "";
    await save(`${test}-${sceneName}${tag}.json`, result);
    say(`${test} (${sceneName}): ${result.error ?? "done"}`);
  }

  onMount(async () => {
    const dpr = devicePixelRatio;
    canvas.width = Math.round(canvas.clientWidth * dpr);
    canvas.height = Math.round(canvas.clientHeight * dpr);
    say(`${prefix}: ${ua}`);
    say(`WebGPU: ${"gpu" in navigator ? "available" : "NOT available"}`);
    const cfg = await invoke<RunConfig>("run_config");
    if (!cfg.run) { say("Nothing to run: set SUNDAYLOOPS_RUN (and SUNDAYLOOPS_SCENES)."); return; }
    const q = new URLSearchParams(cfg.args);
    const tests = cfg.run.split(",");
    // corpus=<name>: names the corpus checks' results (match-references.json), so runs on the Metal
    // corpus and the reference corpus don't overwrite each other's.
    const corpusTag = q.get("corpus") ? `-${q.get("corpus")}` : "";
    const list = (k: string) => (q.get(k) ? q.get(k)!.split(",").filter(Boolean) : []);
    const saveBytes = async (name: string, bytes: ArrayBuffer) => {
      await invoke("save_result_bytes", bytes, { headers: { name: encodeURIComponent(`${prefix}-${name}`) } });
    };
    // Milestone 5: records the reference corpus (src/checks/record.ts): out=, images=, examples=, replace=, commit=.
    if (tests.includes("record")) {
      const { record } = await import("./checks/record");
      const result = await record({ out: q.get("out") ?? "", images: q.get("images") ?? "", examples: list("examples"),
        replace: list("replace"), only: cfg.scenes ? cfg.scenes.split(",") : [], commit: q.get("commit") ?? "",
        allSheets: q.get("sheets") === "all" }, say, saveBytes);
      await save("record.json", { shell: prefix, userAgent: ua, at: new Date().toISOString(), ...result });
    }
    // The corpus checks run once over every scene (or those whose names contain one of SUNDAYLOOPS_SCENES).
    for (const t of tests.filter((t) => t === "match" || t === "loops")) {
      const filter = cfg.scenes ? cfg.scenes.split(",") : [];
      // pictures=1: failing frames are saved as PNGs beside the results.
      const picture = q.get("pictures") ? async (name: string, png: Blob) => {
        await invoke("save_result_bytes", await png.arrayBuffer(), { headers: { name: encodeURIComponent(`${prefix}-${name}`) } });
      } : null;
      const result = await runCorpus(t as "match" | "loops", q.get("scenes") ?? "", filter, say, picture);
      await save(`${t}${corpusTag}.json`, { gpu: gpuInfo, shell: prefix, userAgent: ua, at: new Date().toISOString(), ...result });
      say(`${t}: ${result.scenes - result.failed.length} of ${result.scenes} pass${result.failed.length ? `; failed: ${result.failed.join(", ")}` : ""}`);
    }
    // Milestone S phase 2: the checks against Swift's figures, and Randomise's speed.
    if (tests.includes("checks")) {
      const { runChecks } = await import("./checks/phase2");
      const result = await runChecks(q.get("scenes") ?? "", cfg.scenes ? cfg.scenes.split(",") : [], say);
      await save(`checks${corpusTag}.json`, { gpu: gpuInfo, shell: prefix, userAgent: ua, at: new Date().toISOString(), ...result });
      say(`checks: ${result.scenes - result.failed.length} of ${result.scenes} agree with the corpus${result.failed.length ? `; not: ${result.failed.join(", ")}` : ""}`);
    }
    if (tests.includes("randomise")) {
      const { runRandomise } = await import("./checks/phase2");
      const result = await runRandomise(say, q.get("presets")?.split(","));
      await save("randomise.json", { gpu: gpuInfo, shell: prefix, userAgent: ua, at: new Date().toISOString(), ...result });
    }
    // mips: an image's mip levels as the renderer makes them (image=<file>), to compare with Metal's.
    if (tests.includes("mips")) {
      const file = q.get("image") ?? "";
      const cut = Math.max(file.lastIndexOf("/"), file.lastIndexOf("\\"));
      const r = await Renderer.create("rgba32float");
      const levels = await r.imageLevels(await folderAssets(file.slice(0, cut)), file.slice(cut + 1));
      for (const [l, lv] of levels.entries()) {
        await invoke("save_result_bytes", lv.data, { headers: { name: encodeURIComponent(`${prefix}-level-${l}-${lv.width}x${lv.height}.rgba`) } });
      }
      say(`mips: ${levels.length} levels saved`);
    }
    // The WebGPU spike's checks, per scene (its own renderer and scenes).
    const spikeTests = tests.filter((t) => !["match", "loops", "mips", "checks", "randomise", "record"].includes(t));
    if (spikeTests.length) {
      for (const sc of (cfg.scenes || "gradient-snow").split(",")) {
        for (const t of spikeTests) await runOne(t, sc, q);
      }
    }
    await save("done.json", { run: cfg.run, scenes: cfg.scenes, at: new Date().toISOString() });
    say("done");
    if (cfg.quit) await invoke("quit");
  });
</script>

<main>
  <canvas bind:this={canvas}></canvas>
  <pre>{log.join("\n")}</pre>
</main>

<style>
  main { display: flex; flex-direction: column; height: 100vh; margin: 0; background: #111; color: #ccc; }
  canvas { width: 100%; flex: 1; min-height: 0; background: #000; }
  pre { height: 9rem; overflow: auto; margin: 0; padding: 0.5rem; font-size: 12px; }
</style>
