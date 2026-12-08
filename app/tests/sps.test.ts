// The H.264 range fix (src/export/sps.ts), on the decoder configuration
// WebKit wrote in Tauri on the Mac (video_full_range_flag set).
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "vitest";
import { isFullRangeSPS, videoRangeAvcC } from "../src/export/sps";

const avcC = new Uint8Array(readFileSync(join(__dirname, "webkit-avcC.bin")));
const sps = (a: Uint8Array) => a.subarray(8, 8 + ((a[6] << 8) | a[7]));

test("WebKit's SPS says full range, and the fix makes it video range, changing nothing else", () => {
  expect(isFullRangeSPS(sps(avcC))).toBe(true);
  const fixed = videoRangeAvcC(avcC);
  expect(isFullRangeSPS(sps(fixed))).toBe(false);
  expect(fixed.length).toBe(avcC.length);
  const diff = [...fixed].map((b, i) => b ^ avcC[i]).filter((x) => x !== 0);
  expect(diff.length).toBe(1);                       // one byte, one bit
  expect(diff[0].toString(2).replace(/0/g, "").length).toBe(1);
  expect(videoRangeAvcC(fixed)).toEqual(fixed);      // already video range: unchanged
});
