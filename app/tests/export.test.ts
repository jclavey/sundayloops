// The post-export checks' pieces that don't need a GPU or a decoder: reading
// MP4s back (ours and AVFoundation's), the rate measures and the second-pass
// decisions, and the verdict on the join.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, test } from "vitest";
import { readMp4 } from "../src/export/mp4read";
import { mp4 } from "../src/checks/mp4.js";
import { judgeRate, measureRate, firstRateControl, webkitYield, qpForQuality } from "../src/export/rate";
import { judge, meanAbsDiff, psnr, type ExportReport } from "../src/export/verify";
import { bitrate, type ExportSettings } from "../src/core/project";
import { banding, idealLuma } from "../src/export/banding";

describe("reading MP4s", () => {
  test("an AVFoundation export (the Swift app's): 540p24, 1 s, keyframes every half second", () => {
    const t = readMp4(new Uint8Array(readFileSync(join(__dirname, "native-540p24.mp4"))));
    expect([t.width, t.height, t.timescale]).toEqual([960, 540, 600]);
    expect(t.samples.length).toBe(24);
    expect(t.duration).toBe(600);
    expect(t.codec).toMatch(/^avc1\.64/);
    expect(t.colour).toEqual({ primaries: 1, transfer: 1, matrix: 1, fullRange: false });
    expect(t.avcC?.[0]).toBe(1);
    const pts = t.samples.map((s) => s.pts).sort((a, b) => a - b);
    expect(pts).toEqual(pts.map((_, i) => i * 25));
    expect(t.samples.flatMap((s, i) => (s.key ? [i] : []))).toEqual([0, 12]);
    // Each sample is AVCC: length-prefixed NAL units that fill it exactly.
    for (const s of t.samples) {
      let p = 0;
      while (p < s.data.length) p += 4 + ((s.data[p] << 24) | (s.data[p + 1] << 16) | (s.data[p + 2] << 8) | s.data[p + 3]);
      expect(p).toBe(s.data.length);
    }
  });

  test("our own writer's files read back exactly, reordered frames included", () => {
    const samples = [0, 3, 1, 2, 4].map((n, i) => ({ data: new Uint8Array(10 + i).fill(n), key: i === 0 || i === 4, pts: n * 10, dts: i * 10 }));
    const avcC = new Uint8Array([1, 0x64, 0, 0x2a, 0xff, 0xe0, 0]);
    const file = mp4({ width: 1280, height: 720, timescale: 600, frameDuration: 10, avcC, samples });
    const t = readMp4(file);
    expect([t.width, t.height, t.timescale, t.duration]).toEqual([1280, 720, 600, 50]);
    expect(t.codec).toBe("avc1.64002A");
    expect(t.avcC).toEqual(avcC);
    expect(t.samples.map((s) => ({ data: s.data, key: s.key, pts: s.pts, dts: s.dts }))).toEqual(samples);
  });

  test("a cut-short file is refused, not misread", () => {
    const file = readFileSync(join(__dirname, "native-540p24.mp4"));
    expect(() => readMp4(new Uint8Array(file.subarray(0, file.length - 1000)))).toThrow();
  });
});

describe("rate", () => {
  const high: ExportSettings = { resolution: "p1080", fps: 60, quality: "high" };

  test("the busiest second wraps round the loop", () => {
    const frames = Array(10).fill(100);
    frames[9] = 1000; frames[0] = 1000;               // a busy second that spans the join
    const r = measureRate(frames, 2);
    expect(r.average).toBeCloseTo(((8 * 100 + 2000) * 8 * 2) / 10);
    expect(r.peak).toBeCloseTo((2000 * 8 * 2) / 2);
  });

  test("bitrate mode: in line or under passes; over is encoded again, scaled down", () => {
    const rc = firstRateControl(high, false);
    expect(rc).toEqual({ kind: "bitrate", ask: Math.round(bitrate(high) / webkitYield), grain: 3 });
    const target = bitrate(high);
    expect(judgeRate(rc, { average: target * 1.05, peak: target * 1.4 }, high).ok).toBe(true);
    const over = judgeRate(rc, { average: target * 1.25, peak: target * 1.5 }, high);
    expect(over.ok).toBe(false);
    expect(over.retry).toEqual({ ...rc, ask: Math.round(rc.ask / 1.25) });
    expect(judgeRate(rc, { average: target * 0.5, peak: target * 0.6 }, high)).toMatchObject({ ok: true, retry: null });
    // Maximum: the encoder's ceiling, not worth another pass (25 Mbps of 55.6 asked).
    const max: ExportSettings = { ...high, quality: "maximum" };
    const maxRc = firstRateControl(max, false);
    expect(judgeRate(maxRc, { average: 25.2e6, peak: 26.7e6 }, max)).toMatchObject({ ok: true, retry: null });
    // A heavy busiest second limits the next ask even when the average is fine.
    const peaky = judgeRate(rc, { average: target, peak: target * 2 }, high);
    expect(peaky.retry?.kind === "bitrate" && peaky.retry.ask).toBe(Math.round(rc.ask * 0.75));
  });

  test("QP mode: only a cap; over it, the QP goes up by 6 for each doubling", () => {
    const rc = firstRateControl(high, true);
    expect(rc).toEqual({ kind: "qp", qp: qpForQuality.high, grain: 5 });
    const target = bitrate(high);
    expect(judgeRate(rc, { average: target * 0.4, peak: target * 0.6 }, high).ok).toBe(true);
    const over = judgeRate(rc, { average: target * 3, peak: target * 3 }, high);
    expect(over.retry).toEqual({ ...rc, qp: rc.qp + 6 });
  });
});

describe("the join", () => {
  const report = (steps: number[], keyframes = [0, 20, 40]): ExportReport => ({
    width: 1920, height: 1080, expectedWidth: 1920, expectedHeight: 1080, frames: steps.length, expectedFrames: steps.length,
    decodedFrames: steps.length, timingOK: true, seconds: 1, bytes: 1, keyframes, frameBytes: [], mbps: 1, peakMbps: 1, targetMbps: 1,
    colourOK: true, colourNote: "", steps, psnr: [], decodeError: "", decodedAs: "", banding: [], bandingBefore: [] });
  const even = Array(60).fill(0.5);

  test("a step like its neighbours passes", () => {
    expect(judge(report(even)).passed).toBe(true);
  });
  test("a jump fails, unless it's no bigger than the steps into other keyframes", () => {
    const jump = [...even]; jump[59] = 1.2;
    expect(judge(report(jump)).joinOK).toBe(false);
    expect(judge(report(jump)).problems.join()).toMatch(/jumps/);
    const keyed = [...jump]; keyed[19] = 1.1; keyed[39] = 1.1;
    expect(judge(report(keyed)).joinOK).toBe(true);
  });
  test("a pause fails", () => {
    const pause = [...even]; pause[59] = 0.1;
    expect(judge(report(pause)).problems.join()).toMatch(/pauses/);
  });
  test("a still clip passes", () => {
    expect(judge(report(Array(60).fill(0.01))).passed).toBe(true);
  });
  test("wrong frame count, uneven timing and colour are each reported", () => {
    const r = { ...report(even), frames: 59, decodedFrames: 59, timingOK: false, colourOK: false, colourNote: "the stream's SPS says full range" };
    expect(judge(r).problems.length).toBe(3);
  });
  test("luma measures", () => {
    const a = new Uint8Array([16, 16, 235, 235]), b = new Uint8Array([17, 15, 235, 235]);
    expect(meanAbsDiff(a, b)).toBe(0.5);
    expect(psnr(a, a)).toBe(99);
    expect(psnr(a, b)).toBeCloseTo(10 * Math.log10((219 * 219) / 0.5));
  });
});

describe("banding", () => {
  // A slow dark ramp across 256 pixels: rounded, it steps every ~25 pixels (contours); dithered, it doesn't.
  const w = 256, h = 64;
  const ideal = new Float64Array(w * h).map((_, i) => 20 + (10 * (i % w)) / w);
  test("contour steps measure; fine noise averages away", () => {
    const rounded = Uint8Array.from(ideal, (v) => Math.round(v));
    const noisy = Uint8Array.from(ideal, (v, i) => Math.round(v + (((i * 2654435761) >>> 0) / 2 ** 32 - 0.5)));
    const steps = banding(rounded, ideal, w, h, 0), dithered = banding(noisy, ideal, w, h, 0);
    expect(steps.blurredRMS).toBeGreaterThan(0.1);
    expect(dithered.blurredRMS).toBeLessThan(steps.blurredRMS / 2);
    expect(dithered.rawRMS).toBeGreaterThan(steps.rawRMS);
  });
  test("ideal luma is Rec. 709, video range", () => {
    expect([...idealLuma(new Float32Array([0, 0, 0, 1, 1, 1, 1, 1, 2, -1, 0, 1]))]).toEqual([16, 235, 16 + 219 * 0.2126]);   // clamped: (2, -1, 0) is red
  });
});
