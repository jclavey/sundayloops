// An experiment (feedback of 18 Dec 2026): how often the loop check's step
// ratios fail at ordinary frames, where there is no join, for each layer of
// some projects. If ordinary frames fail often, a failure at the real join
// says nothing. Each layer is checked solo, as the assistant's check does, at
// several seeds and check sizes, with the ratios as loopCheck judges them
// (four neighbours) and with a wider neighbourhood (sixteen).
//
// SUNDAYLOOPS_RUN=joins, SUNDAYLOOPS_ARGS=projects=<a.json>,<b.json>&sizes=192x108,384x216&seeds=3&centres=24
// (realOnly=1: only the real join, for many seeds; verdict=1: the loop check itself, in the assistant's words)

import { invoke } from "@tauri-apps/api/core";
import { decodeProject } from "../core/file";
import { loopPlan } from "../core/solver";
import { folderAssets } from "../files/assets";
import { meanAbsDiff, renderer, showProject, solo } from "./render";
import { describeLoop, loopCheck } from "./loopCheck";
import { describe } from "../assistant/tools";

const ratioRange = [0.75, 1.33];
const inRange = (x: number) => x >= ratioRange[0] && x <= ratioRange[1];
const median = (v: number[]) => {
  const s = [...v].sort((a, b) => a - b);
  return s.length % 2 === 1 ? s[(s.length - 1) / 2] : (s[s.length / 2 - 1] + s[s.length / 2]) / 2;
};

export interface JoinsRow {
  project: string; layer: string; type: string; seed: number; size: string; frames: number;
  /** At the real join: step ratio and two-frame ratio, four neighbours. */
  joinRatio: number; joinTwo: number;
  /** Share of ordinary points failing, four neighbours and sixteen. */
  failNarrow: number; failWide: number;
  /** Ordinary step ratios (four neighbours): the 5th and 95th percentiles. */
  ratioP5: number; ratioP95: number;
  /** Median one-frame step, as a share of full brightness. */
  typicalStep: number;
  /** Every ordinary point's step ratio and two-frame ratio (four neighbours), to try other rules on. */
  ordinary: [number, number][];
}

/** Ratios with the join between frames c-1 and c, from frames c-9 ... c+8 (k: their index). */
function judge(f: (k: number) => Float32Array) {
  const d = (a: number, b: number) => meanAbsDiff(f(a), f(b));
  const join = d(-1, 0), twoJoin = d(-2, 0);
  const narrow = median([d(-3, -2), d(-2, -1), d(0, 1), d(1, 2)]);
  const narrowTwo = median([d(-3, -1), d(-1, 1), d(0, 2)]);
  const one: number[] = [], two: number[] = [];
  for (let k = -9; k < 8; k++) if (k !== -1) one.push(d(k, k + 1));
  for (let k = -9; k < 7; k++) if (k !== -2 && k !== -1) two.push(d(k, k + 2));
  const wide = median(one), wideTwo = median(two);
  const r = (a: number, b: number) => (b > 0 ? a / b : 1);
  return { ratio: r(join, narrow), two: r(twoJoin, narrowTwo), wideRatio: r(join, wide), wideTwo: r(twoJoin, wideTwo), typical: narrow };
}

export async function runJoins(args: URLSearchParams, say: (s: string) => void): Promise<JoinsRow[]> {
  const list = (k: string, d: string) => (args.get(k) ?? d).split(",").filter(Boolean);
  const sizes = list("sizes", "192x108").map((s) => s.split("x").map(Number) as [number, number]);
  const seeds = +(args.get("seeds") ?? 3), centres = +(args.get("centres") ?? 24);
  const r = await renderer();
  const rows: JoinsRow[] = [];
  for (const path of list("projects", "")) {
    const { json, assets } = await invoke<{ json: string; assets: string }>("read_project", { path });
    const p = decodeProject(json), plan = loopPlan(p), n = plan.frameCount, source = await folderAssets(assets);
    const name = path.split(/[\\/]/).pop()!;
    if (args.get("verdict")) {
      for (let i = 1; i <= p.layers.length; i++) {
        const t0 = performance.now();
        const res = await loopCheck(r, i < p.layers.length ? solo(p, i) : p, plan, source);
        say(`verdict: ${name} ${i < p.layers.length ? p.layers[i].name : "whole project"}: ${describe(res)} [${describeLoop(res)}] ${Math.round(performance.now() - t0)} ms`);
      }
      continue;
    }
    for (let i = 1; i < p.layers.length; i++) {
      const layer = p.layers[i];
      for (let s = 0; s < seeds; s++) {
        const seed = s === 0 ? layer.seed : (layer.seed + s * 0x9e3779b9) >>> 0;
        const one = solo({ ...p, layers: p.layers.map((l, j) => (j === i ? { ...l, seed } : l)) }, i);
        await showProject(r, one, plan, source);
        for (const [w, h] of sizes) {
          const at = async (c: number) => {
            const frames = new Map<number, Float32Array>();
            for (let k = -9; k <= 8; k++) frames.set(k, await r.readPixels(((((c + k) % n) + n) % n) / n, w, h));
            return judge((k) => frames.get(k)!);
          };
          const real = await at(0);
          let failNarrow = 0, failWide = 0;
          const ratios: number[] = [], typical: number[] = [], ordinary: [number, number][] = [];
          for (let j = 1; j <= (args.get("realOnly") ? 0 : centres); j++) {
            const c = Math.round((j * n) / (centres + 1));
            const o = await at(c);
            if (!(inRange(o.ratio) && inRange(o.two))) failNarrow++;
            if (!(inRange(o.wideRatio) && inRange(o.wideTwo))) failWide++;
            ratios.push(o.ratio); typical.push(o.typical); ordinary.push([+o.ratio.toFixed(4), +o.two.toFixed(4)]);
          }
          ratios.sort((a, b) => a - b);
          if (!ratios.length) ratios.push(NaN);
          const row: JoinsRow = { project: name, layer: layer.name, type: layer.content.type.id, seed, size: `${w}x${h}`, frames: n,
            joinRatio: +real.ratio.toFixed(3), joinTwo: +real.two.toFixed(3),
            failNarrow: +(failNarrow / centres).toFixed(3), failWide: +(failWide / centres).toFixed(3),
            ratioP5: +ratios[Math.floor(0.05 * ratios.length)].toFixed(3), ratioP95: +ratios[Math.min(ratios.length - 1, Math.floor(0.95 * ratios.length))].toFixed(3),
            typicalStep: +median(typical).toExponential(2), ordinary };
          rows.push(row);
          if (!args.get("realOnly")) say(`joins: ${name} ${layer.name} seed ${seed} ${row.size}: join ${row.joinRatio}/${row.joinTwo}, ordinary fail ${row.failNarrow} (wide ${row.failWide})`);
        }
      }
    }
  }
  return rows;
}
