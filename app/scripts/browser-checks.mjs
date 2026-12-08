// Runs the renderer checks over the corpus in headless Chrome (development
// server), to check browsers other than the app's own: Chrome has WebCodecs'
// ImageDecoder, which WebView2 uses for images and WebKit lacks.
//
//   npm run dev &   then   node scripts/browser-checks.mjs match [scene,filters] > result.json
//
// Needs Google Chrome; uses its DevTools protocol (Node's own WebSocket).
import { spawn } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const [test = "match", scenes = ""] = process.argv.slice(2);
const chrome = process.env.CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const port = 9333;
const url = `http://localhost:1420/?corpus=${test}&scenes=${encodeURIComponent(scenes)}`;
const proc = spawn(chrome, ["--headless=new", `--remote-debugging-port=${port}`, "--enable-unsafe-webgpu",
  `--user-data-dir=${mkdtempSync(join(tmpdir(), "chrome-checks-"))}`, "about:blank"], { stdio: "ignore" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
try {
  let target;
  for (let i = 0; i < 50 && !target; i++) {
    await sleep(200);
    try { target = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find((t) => t.type === "page"); } catch {}
  }
  if (!target) throw new Error("Chrome didn't start");
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((r) => ws.addEventListener("open", r));
  let id = 0;
  const waiting = new Map();
  ws.addEventListener("message", (e) => {
    const m = JSON.parse(e.data);
    if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m.result); waiting.delete(m.id); }
    if (m.method === "Runtime.consoleAPICalled") console.error(m.params.args.map((a) => a.value).join(" "));
  });
  const send = (method, params = {}) => new Promise((r) => { const n = ++id; waiting.set(n, r); ws.send(JSON.stringify({ id: n, method, params })); });
  await send("Runtime.enable");
  await send("Page.navigate", { url });
  for (let i = 0; i < 1800; i++) {
    await sleep(1000);
    const r = await send("Runtime.evaluate", { expression: "JSON.stringify(window.checkResult ?? null)", returnByValue: true });
    if (r?.result?.value && r.result.value !== "null") { process.stdout.write(r.result.value); break; }
  }
  ws.close();
} finally {
  proc.kill();
}
