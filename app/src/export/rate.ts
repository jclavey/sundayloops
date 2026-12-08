// Rate control for each platform, and what an export's size may come out at.
//
// Windows (WebView2, Media Foundation): constant quality, a QP per quality
// level with grain 5. It ignores bitrate targets, so the size is whatever
// the picture needs; a cap catches the rare stack that needs far more.
//
// Mac (WebKit, VideoToolbox): no constant quality, so the quality level's
// bitrate, asked for as target ÷ 0.72 since WebKit undershoots, with grain 3.
// It has no peak limit either, so both the average and the busiest second are
// checked after encoding, and the export is encoded once more with a
// lower bitrate if either is too high.
//
// Either way at most one more pass is made, from the first pass's figures.

import { bitrate, type ExportSettings, type Quality } from "../core/project";

export type RateControl =
  | { kind: "qp"; qp: number; grain: number }
  | { kind: "bitrate"; ask: number; grain: number };

/**
 * QP for each quality level where the encoder takes one (WebView2). Calibrated on Windows (NVIDIA and Intel,
 * 8 December 2026) so each level is at least as sharp and no more banded than the Mac's at that level, in
 * smaller files: Standard 52.0–53.2 dB (Mac 50.6–51.5), High 53.7–54.7 (Mac 52.0–52.6), Maximum 54.4–56.0
 * (Mac 52.7–52.9). Intel's encoder goes no lower than 10.
 */
export const qpForQuality: Record<Quality, number> = { standard: 16, high: 12, maximum: 10 };
export const qpGrain = 5;
export const bitrateGrain = 3;
/** WebKit makes about 72% of the bitrate asked for (part 1: 18.1 Mbps for 25). */
export const webkitYield = 0.72;
const maxQP = 30;

/** Bitrate mode: the average may be this far over the target, and the busiest second this far. */
export const bitrateBounds = { high: 1.15, peak: 1.6 };
/** QP mode: a cap on size only (quality is constant), against the level's nominal bitrate. */
export const qpCaps = { average: 1.5, peak: 2.25 };

export function firstRateControl(e: ExportSettings, qpSupported: boolean): RateControl {
  return qpSupported
    ? { kind: "qp", qp: qpForQuality[e.quality], grain: qpGrain }
    : { kind: "bitrate", ask: Math.round(bitrate(e) / webkitYield), grain: bitrateGrain };
}

/** Average and busiest-second bitrates, in bits a second, from each frame's size. The loop repeats, so seconds wrap. */
export function measureRate(frameBytes: number[], fps: number): { average: number; peak: number } {
  const n = frameBytes.length;
  const total = frameBytes.reduce((a, b) => a + b, 0);
  const average = (total * 8 * fps) / n;
  const w = Math.min(Math.round(fps), n);
  let sum = 0;
  for (let i = 0; i < w; i++) sum += frameBytes[i];
  let most = sum;
  for (let i = 1; i < n; i++) {
    sum += frameBytes[(i + w - 1) % n] - frameBytes[i - 1];
    most = Math.max(most, sum);
  }
  return { average, peak: (most * 8 * fps) / w };
}

export interface RateJudgement {
  ok: boolean;
  /** The rate control for one more pass, if this one is out of line. */
  retry: RateControl | null;
  note: string;
}

const mbps = (b: number) => `${(b / 1e6).toFixed(1)} Mbps`;

/** Whether a pass's size is in line for the export settings, and if not, what to ask for next time. */
export function judgeRate(rc: RateControl, rate: { average: number; peak: number }, e: ExportSettings): RateJudgement {
  const target = bitrate(e);
  const a = rate.average / target, p = rate.peak / target;
  if (rc.kind === "bitrate") {
    // Under the target is fine: WebKit then tops out, as VideoToolbox does natively (heavy at Maximum made 30 Mbps
    // whether asked for 56 or 73), so another pass comes out the same. Only too big is encoded again.
    if (a <= bitrateBounds.high && p <= bitrateBounds.peak) return { ok: true, retry: null, note: "" };
    // Scale what was asked for by how far the result missed, keeping the busiest second under 1.5× the target.
    const scale = Math.min(1 / a, 1.5 / p);
    const ask = Math.round(Math.min(Math.max(rc.ask * scale, target * 0.5), target * 3));
    return { ok: false, retry: { ...rc, ask },
      note: `${mbps(rate.average)} average, ${mbps(rate.peak)} at the busiest second, for a target of ${mbps(target)}` };
  }
  const over = Math.max(a / qpCaps.average, p / qpCaps.peak);
  if (over <= 1) return { ok: true, retry: null, note: "" };
  // H.264's bitrate roughly halves for every 6 steps of QP.
  const qp = Math.min(maxQP, rc.qp + Math.max(1, Math.ceil(6 * Math.log2(over))));
  return { ok: false, retry: qp > rc.qp ? { ...rc, qp } : null,
    note: `${mbps(rate.average)} average, ${mbps(rate.peak)} at the busiest second, over the cap of ${mbps(target * qpCaps.average)}` };
}

export function describeRate(rc: RateControl): string {
  return rc.kind === "qp" ? `QP ${rc.qp}, grain ${rc.grain}` : `${mbps(rc.ask)} asked for, grain ${rc.grain}`;
}
