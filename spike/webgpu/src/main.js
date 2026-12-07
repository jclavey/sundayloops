import * as T from "./tests.js";
import { Renderer } from "./renderer.js";

const log = (s) => { document.getElementById("log").textContent += s + "\n"; };
const canvas = document.getElementById("canvas");
canvas.width = Math.round(1280 * devicePixelRatio);
canvas.height = Math.round(720 * devicePixelRatio);

const q = new URLSearchParams(location.search);
const ua = navigator.userAgent;
const os = /Windows/.test(ua) ? "windows-" : /iPad|iPhone/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? "ipad-" : "";
const browser = os + (/Edg\//.test(ua) ? "edge" : /Chrome\//.test(ua) ? "chrome" : /Firefox\//.test(ua) ? "firefox" : /Safari\//.test(ua) ? "safari" : "other");

async function post(name, body) {
  await fetch(`results/${browser}-${name}`, { method: "POST", body });
}

// A variant like "q12-g5-d1.5": QP 12, grain 5 pixels, dither 1.5 codes.
function parseVariant(v) {
  const out = { name: v };
  for (const part of v.split("-")) {
    // q12: constant quality at QP 12; b25: an average of 25 Mbps instead.
    const m = part.match(/^([qgdb])([\d.]+)$/);
    if (m) out[{ q: "qp", g: "grain", d: "dither", b: "mbps" }[m[1]]] = m[2];
  }
  return out;
}
const tagFor = (variant) => {
  const t = [q.get("tag"), variant.name].filter(Boolean).join("-");
  return t ? "-" + t : "";
};

async function run(test, sceneName, variant = {}) {
  const scene = await T.loadScene(sceneName);
  log(`${test} (${sceneName})…`);
  let result;
  try {
    switch (test) {
      case "hash": result = await T.hashCheck(); break;
      case "mips": result = await T.mips(scene, post); break;
      case "parity": result = await T.parity(scene, post); break;
      case "loop": result = await T.loopCheck(scene); break;
      case "readback": result = await T.readback(scene); break;
      case "bench": result = await T.bench(scene, { batch: +(q.get("batch") ?? 240),
        ...(q.get("benchHeights") ? { heights: q.get("benchHeights").split(",").map(Number) } : {}) }); break;
      case "preview": result = await T.preview(scene, canvas, {
        seconds: +(q.get("seconds") ?? 6), heights: (q.get("heights") ?? "360,540,720").split(",").map(Number) }); break;
      case "export": {
        if (q.get("bitrate")) scene.export.bitrate = +q.get("bitrate");
        if (variant.mbps) scene.export.bitrate = +variant.mbps * 1e6;
        result = await T.exportVideo(scene, { bitrateMode: q.get("bitrateMode") ?? "variable",
          quantizer: (variant.qp ?? q.get("qp")) != null ? +(variant.qp ?? q.get("qp")) : null,
          grain: +(variant.grain ?? q.get("grain") ?? 3), dither: +(variant.dither ?? q.get("dither") ?? 1),
          status: (s) => { document.title = s; } });
        result.grain = +(variant.grain ?? q.get("grain") ?? 3);
        result.ditherAmplitude = +(variant.dither ?? q.get("dither") ?? 1);
        if (result.file) { await post(`${sceneName}${tagFor(variant)}.mp4`, result.file); delete result.file; }
        break;
      }
    }
  } catch (e) {
    result = { error: String(e), stack: e.stack };
  }
  // If the GPU device was lost, say when and why (it's shared by every test).
  if (Renderer.lost) result.deviceLost = Renderer.lost;
  result = { test, scene: sceneName, browser, userAgent: ua, at: new Date().toISOString(), ...result };
  log(JSON.stringify(result, null, 1));
  await post(`${test}-${sceneName}${tagFor(variant)}.json`, JSON.stringify(result, null, 2));
  return result;
}

document.querySelectorAll("[data-run]").forEach((b) =>
  b.addEventListener("click", () => run(b.dataset.run, document.getElementById("scene").value)));

// ?run=hash,parity,loop&scene=gradient-snow runs tests in order, then posts "done".
if (q.get("run")) {
  (async () => {
    // ?scenes=embers,sprites runs the tests on each scene in turn.
    for (const sc of (q.get("scenes") ?? q.get("scene") ?? "gradient-snow").split(",")) {
      for (const t of q.get("run").split(",")) {
        // ?run=export&variants=q12,q10,q12-g5 runs one export per variant.
        if (t === "export" && q.get("variants")) {
          for (const v of q.get("variants").split(",")) await run(t, sc, parseVariant(v));
        } else await run(t, sc);
      }
    }
    await post("done.json", JSON.stringify({ run: q.get("run"), at: new Date().toISOString() }));
    document.title = "done";
  })();
}
