// Pictures of designs: the project at phase 0 as a small PNG
// (Renderer.thumbnailPNG on the Mac), for project files, the start screen,
// the preset gallery and the Randomise grid. One offscreen renderer, shared
// with the preview's GPU device, does one picture at a time.

import { hash, mix, unit } from "../core/hash";
import type { Project } from "../core/project";
import { buildScene } from "../core/scene";
import { loopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import { keptRenderer, type Renderer } from "./renderer";

export const thumbnailSize = { width: 320, height: 180 };
/** The picture saved in a project file: larger, since Finder and Explorer
 *  (through the Quick Look extension, `quicklook/`) show it at up to 512 px. */
export const fileThumbnailSize = { width: 640, height: 360 };

const renderer = keptRenderer("rgba32float");
let queue: Promise<unknown> = Promise.resolve();

/** Runs `job` after the ones before it, with the offscreen renderer. */
function serial<T>(job: (r: Renderer) => Promise<T>): Promise<T> {
  const next = queue.then(async () => job(await renderer()));
  queue = next.catch(() => {});
  return next;
}

/** RGBA floats (display-encoded sRGB, rows from the top) to 8 bits, with the
 *  stills' triangular dither, one code either way, fixed per pixel (PNG.image). */
export function toBytes(px: Float32Array, width: number, height: number): Uint8ClampedArray<ArrayBuffer> {
  const out = new Uint8ClampedArray(width * height * 4);
  for (let i = 0; i < width * height; i++) {
    const x = i % width, y = Math.floor(i / width);
    for (let c = 0; c < 3; c++) {
      const h1 = hash(x, y, 0x5711, c), h2 = mix((h1 ^ 0x9e3779b9) >>> 0);
      out[i * 4 + c] = Math.round(px[i * 4 + c] * 255 + unit(h1) + unit(h2) - 1);
    }
    out[i * 4 + 3] = 255;
  }
  return out;
}

/** The design at phase 0 as a PNG. */
export function thumbnailPNG(project: Project, assets: AssetSource, size = thumbnailSize): Promise<Blob> {
  return serial(async (r) => {
    const { width, height } = size;
    await r.setScene(buildScene(project, loopPlan(project)), assets);
    const px = await r.readPixels(0, width, height);
    const canvas = new OffscreenCanvas(width, height);
    canvas.getContext("2d")!.putImageData(new ImageData(toBytes(px, width, height), width, height), 0, 0);
    return canvas.convertToBlob({ type: "image/png" });
  });
}

/** Releases the offscreen renderer's buffers (its kernels and the device stay). */
export function releaseThumbnails() { void serial(async (r) => r.release()); }
