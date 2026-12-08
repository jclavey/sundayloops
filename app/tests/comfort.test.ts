// The flash measure of the comfort check (ComfortCheck.flashArea), with the
// cases from Swift's ComfortTests. The GPU half is checked in the app
// against Swift's figures (check mode `comfort`).

import { describe, expect, test } from "vitest";
import { acceptable } from "../src/checks/safeRandomiser";
import { comfortProblems, flashArea, measure, redValue, type ComfortResult } from "../src/checks/comfort";

function series(frames: number, cells: number, value: (f: number, c: number) => number): Float32Array {
  const v = new Float32Array(frames * cells);
  for (let f = 0; f < frames; f++) for (let c = 0; c < cells; c++) v[f * cells + c] = value(f, c);
  return v;
}
/** A square wave between lo and hi, `hz` full cycles a second, at 60 fps. */
const square = (f: number, hz: number, lo: number, hi: number, fps = 60) => (((f / fps) * hz) % 1 < 0.5 ? lo : hi);
const area = (v: Float32Array, frames: number, cells: number) => flashArea(v, frames, cells, 60, 0.1, 0.8);

describe("flash area", () => {
  test("fast flashing fails", () => {
    expect(area(series(600, 10, (f) => square(f, 5, 0, 0.5)), 600, 10)).toBe(1);
  });
  test("three flashes a second is allowed", () => {
    expect(area(series(600, 10, (f) => square(f, 3, 0, 0.5)), 600, 10)).toBe(0);
    expect(area(series(600, 10, (f) => square(f, 4, 0, 0.5)), 600, 10)).toBe(1);
  });
  test("small swings and bright-only swings don't count", () => {
    expect(area(series(600, 10, (f) => square(f, 8, 0.2, 0.28)), 600, 10)).toBe(0);
    expect(area(series(600, 10, (f) => square(f, 8, 0.85, 1)), 600, 10)).toBe(0);
    expect(area(series(600, 10, (f) => 0.4 + 0.3 * Math.sin((f / 600) * 2 * Math.PI) + (f % 2 === 0 ? 0.04 : 0)), 600, 10)).toBe(0);
  });
  test("area is the fraction flashing at once", () => {
    const v = series(600, 20, (f, c) => {
      if (c < 3 && f < 60) return square(f, 6, 0, 0.6);
      if (c >= 3 && c < 5 && f >= 240 && f < 300) return square(f, 6, 0, 0.6);
      return 0.1;
    });
    expect(area(v, 600, 20)).toBe(0.15);
  });
  test("flashing across the join counts", () => {
    expect(area(series(600, 4, (f) => (f < 30 || f >= 570 ? square(f, 8, 0, 0.6) : 0.1)), 600, 4)).toBe(1);
  });
  test("red flashes use WCAG's red measure", () => {
    expect(redValue([0.5, 0.02, 0.02])).toBeGreaterThan(20);
    expect(redValue([0.5, 0.3, 0.3])).toBe(0);
    const v = series(600, 4, (f) => square(f, 5, 0, redValue([0.3, 0, 0])));
    expect(flashArea(v, 600, 4, 60, 20, undefined)).toBe(1);
  });
});

describe("results", () => {
  const ok: ComfortResult = { brightestMean: 0.1, brightestFrame: 0, flashArea: 0, redFlashArea: 0, frameRate: 30 };
  test("brightness from cells, with the brightest frame and Swift's message", () => {
    const data = new Float32Array(3 * 2 * 2);
    [0.1, 0, 0.1, 0, 0.5, 0, 0.3, 0, 0.2, 0, 0.2, 0].forEach((x, i) => (data[i] = x));
    const r = measure(data, 3, 2, 30);
    expect(r.brightestFrame).toBe(1);
    expect(r.brightestMean).toBeCloseTo(0.4, 6);
    expect(comfortProblems(r)).toEqual(["too bright for lyrics on top: the brightest moment (at 0.0s) averages 0.40 relative luminance; the limit is 0.30. Darken the background, lower opacities or intensities, or use darker colours"]);
  });
  test("a variation failing a check is kept only if the original failed it and it's no worse", () => {
    const bright = { ...ok, brightestMean: 0.4 };
    expect(acceptable(bright, ok)).toBe(false);
    expect(acceptable(bright, { ...ok, brightestMean: 0.398 })).toBe(true);
    expect(acceptable(bright, { ...ok, brightestMean: 0.39 })).toBe(false);
    expect(acceptable({ ...ok, flashArea: 0.2 }, { ...ok, flashArea: 0.2 })).toBe(true);
    expect(acceptable({ ...ok, redFlashArea: 0.2 }, ok)).toBe(false);
  });
});
