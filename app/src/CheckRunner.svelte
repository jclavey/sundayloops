<script lang="ts">
  // Check mode's renderer checks (from the WebGPU spike: hash, parity with Metal, loop, speed), run in Tauri's
  // web view (WebKit on the Mac and iPad, WebView2 on Windows), so they can
  // be compared with the same checks in Safari and Chrome.
  import { invoke } from "@tauri-apps/api/core";
  import { onMount } from "svelte";
  // @ts-ignore: still the WebGPU spike's JavaScript.
  import * as T from "./checks/tests.js";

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
    const scene = await T.loadScene(sceneName);
    say(`${test} (${sceneName})…`);
    let result: Record<string, unknown>;
    try {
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
    for (const sc of (cfg.scenes || "gradient-snow").split(",")) {
      for (const t of cfg.run.split(",")) await runOne(t, sc, q);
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
