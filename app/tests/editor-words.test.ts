// The editor's words that depend on results: Randomise's explanation and advice,
// and the readability chip (which says the comfort check's verdict).
import { describe, expect, it } from "vitest";
import { maxFlashArea, maxMeanLuminance, type ComfortResult } from "../src/checks/comfort";
import { advice, noRejections, whyNotKept } from "../src/editor/randomiseText";
import { brightnessToFit, readabilityStatus } from "../src/editor/readabilityText";
import { intensityText, parseIntensity } from "../src/editor/format";

describe("Randomise's words", () => {
  it("lists why tries weren't kept, in order, with plurals", () => {
    expect(whyNotKept(noRejections())).toBe("");
    expect(whyNotKept({ limits: 0, bright: 1, flash: 0 })).toBe("1 was too bright for lyrics.");
    expect(whyNotKept({ limits: 1, bright: 9, flash: 2 })).toBe("9 were too bright for lyrics, 2 flashed and 1 went past a setting's limit.");
    expect(whyNotKept({ limits: 3, bright: 0, flash: 0 })).toBe("3 went past a setting's limit.");
  });

  it("suggests Subtle only when it isn't already Subtle", () => {
    expect(advice("bold", { limits: 0, bright: 5, flash: 0 })).toMatch(/^Subtle/);
    expect(advice("balanced", noRejections())).toMatch(/^Subtle/);
    expect(advice("subtle", { limits: 0, bright: 5, flash: 1 })).toMatch(/too bright.*Brightness/);
    expect(advice("subtle", { limits: 0, bright: 1, flash: 4 })).toMatch(/flash/);
    expect(advice("subtle", { limits: 6, bright: 1, flash: 0 })).toMatch(/limits/);
    expect(advice("subtle", noRejections())).not.toMatch(/gentler|Subtle/);
  });
});

describe("the readability chip", () => {
  const result = (brightestMean: number, flashArea = 0, redFlashArea = 0): ComfortResult =>
    ({ brightestMean, brightestFrame: 90, frameRate: 30, flashArea, redFlashArea });

  it("passes at the comfort check's limits, and fails just over them", () => {
    expect(readabilityStatus(result(maxMeanLuminance)).ok).toBe(true);
    expect(readabilityStatus(result(maxMeanLuminance + 0.01)).label).toBe("Too bright for lyrics");
    expect(readabilityStatus(result(0.1, maxFlashArea + 0.01)).label).toBe("Flashes too fast");
    expect(readabilityStatus(result(0.1, 0, maxFlashArea + 0.01)).label).toBe("Flashes too fast");
    expect(readabilityStatus(result(0.5, 0.5)).label).toBe("Too bright, and flashes");
  });

  it("has a sentence for the Export sheet", () => {
    expect(readabilityStatus(result(0.1)).sentence).toBe("White lyrics will read over it, and nothing flashes.");
    expect(readabilityStatus(result(0.5)).sentence).toBe("Too bright for white lyrics to read well.");
    expect(readabilityStatus(result(0.5, 0.5)).sentence).toMatch(/too bright.*flashes/i);
  });

  it("says when the brightest moment is and how to fix it, Text safe included", () => {
    const hint = readabilityStatus(result(0.5)).hint;
    expect(hint).toContain("3.0 s");
    expect(hint).toMatch(/Brightness/);
    expect(hint).toMatch(/Text safe/);
  });
});

describe("the readability popover's fixes", () => {
  const result = (brightestMean: number): ComfortResult => ({ brightestMean, brightestFrame: 0, frameRate: 30, flashArea: 0, redFlashArea: 0 });

  it("darkens just under the limit, in stops", () => {
    const b = brightnessToFit(result(0.4), 0, -1)!;
    expect(0.4 * 2 ** b).toBeCloseTo(0.9 * maxMeanLuminance);
    expect(brightnessToFit(result(0.4), 0.5, -1)).toBeCloseTo(0.5 + b);
  });

  it("offers nothing when it passes or can't go darker", () => {
    expect(brightnessToFit(result(maxMeanLuminance), 0, -1)).toBeUndefined();
    expect(brightnessToFit(result(0.9), -1, -1)).toBeUndefined();
    expect(brightnessToFit(result(5), 0, -1)).toBe(-1);
  });
});

describe("motion intensity", () => {
  it("shows as a percentage and reads one back, or a multiple typed with ×", () => {
    expect(intensityText(1)).toBe("100%");
    expect(intensityText(0.255)).toBe("26%");
    expect(parseIntensity("150%")).toBe(1.5);
    expect(parseIntensity("80")).toBe(0.8);
    expect(parseIntensity("×1.5")).toBe(1.5);
    expect(parseIntensity("x2")).toBe(2);
    expect(parseIntensity("none")).toBeUndefined();
  });
});
