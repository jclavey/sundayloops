// Image textures as LoopRender's ImageTextures makes them on the Mac: decoded
// unpremultiplied as sRGB, premultiplied as Core Graphics does, and mipmapped
// as Metal's generateMipmaps does (mipmap.wgsl has the measured rules). Used
// by the renderer and by the spike's check renderer.

import { loadWGSL } from "./wgsl";

interface MipPipelines { premultiply: GPUComputePipeline; copy: GPUComputePipeline; centre: GPUComputePipeline; area: GPUComputePipeline }
const pipelines = new WeakMap<GPUDevice, Promise<MipPipelines>>();
const blends = new WeakMap<GPUDevice, GPUTexture>();
const bitmapPremultiplies = new WeakMap<GPUDevice, Promise<boolean>>();
let decoderIsStraight: Promise<boolean> | undefined;

// One pixel, sRGB (200, 100, 50) at alpha 128: decoded straight it stays
// that; premultiplied it comes back about half.
const PROBE = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGM4kWLUAAAFNQHfc2Lj2wAAAABJRU5ErkJggg==";
const probeBlob = () => new Blob([Uint8Array.from(atob(PROBE), (c) => c.charCodeAt(0))], { type: "image/png" });
const looksStraight = (r: number) => Math.abs(r - 200) <= 2;

/** The image formats that can be transparent, by their first bytes (asset blobs have no type). */
async function transparentType(blob: Blob): Promise<string | null> {
  const b = new Uint8Array(await blob.slice(0, 12).arrayBuffer());
  const ascii = (from: number, to: number) => String.fromCharCode(...b.slice(from, to));
  if (b[0] === 0x89 && ascii(1, 4) === "PNG") return "image/png";
  if (ascii(0, 4) === "RIFF" && ascii(8, 12) === "WEBP") return "image/webp";
  if (ascii(0, 3) === "GIF") return "image/gif";
  return null;
}

/**
 * Straight (unpremultiplied) RGBA8 from WebCodecs' ImageDecoder, where there
 * is one. WebView2's ImageBitmap path premultiplies even when asked not to
 * (measured: a 0.7-alpha grey came out at 0.7 of its brightness after our own
 * premultiply), so transparent formats are decoded this way when it's there.
 */
async function decodeStraight(blob: Blob, type: string): Promise<{ width: number; height: number; data: Uint8Array } | null> {
  const Decoder = (globalThis as { ImageDecoder?: any }).ImageDecoder;
  if (!Decoder) return null;
  try {
    if (!(await Decoder.isTypeSupported(type))) return null;
    const decoder = new Decoder({ data: await blob.arrayBuffer(), type, premultiplyAlpha: "none", colorSpaceConversion: "default" });
    const { image } = await decoder.decode();
    const width = image.displayWidth, height = image.displayHeight;
    if (width > 8192 || height > 8192) { image.close(); decoder.close(); return null; }
    const data = new Uint8Array(width * height * 4);
    await image.copyTo(data, { format: "RGBA", colorSpace: "srgb" });
    image.close();
    decoder.close();
    return { width, height, data };
  } catch {
    return null;
  }
}

async function decoderGivesStraight(): Promise<boolean> {
  decoderIsStraight ??= decodeStraight(probeBlob(), "image/png").then((p) => p != null && looksStraight(p.data[0]));
  return decoderIsStraight;
}

/** Whether ImageBitmap plus copyExternalImageToTexture hands over premultiplied colour here (WebView2 does). */
async function bitmapGivesPremultiplied(device: GPUDevice): Promise<boolean> {
  if (!bitmapPremultiplies.has(device)) bitmapPremultiplies.set(device, (async () => {
    const t = await bitmapTexture(device, probeBlob());
    if (!t) return false;
    const buf = device.createBuffer({ size: 256, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const enc = device.createCommandEncoder();
    enc.copyTextureToBuffer({ texture: t }, { buffer: buf, bytesPerRow: 256 }, [1, 1]);
    device.queue.submit([enc.finish()]);
    await buf.mapAsync(GPUMapMode.READ);
    const r = new Uint8Array(buf.getMappedRange())[0];
    buf.unmap(); buf.destroy(); t.destroy();
    return !looksStraight(r);
  })());
  return bitmapPremultiplies.get(device)!;
}

/** The image through ImageBitmap (applies EXIF orientation, as the Mac does), asking for straight colour. */
async function bitmapTexture(device: GPUDevice, blob: Blob): Promise<GPUTexture | null> {
  let bmp: ImageBitmap;
  try { bmp = await createImageBitmap(blob, { premultiplyAlpha: "none", colorSpaceConversion: "default" }); } catch { return null; }
  const w = Math.min(bmp.width, 8192), h = Math.min(bmp.height, 8192);
  const t = device.createTexture({ size: [w, h], format: "rgba8unorm",
    usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC | GPUTextureUsage.RENDER_ATTACHMENT });
  device.queue.copyExternalImageToTexture({ source: bmp }, { texture: t, premultipliedAlpha: false, colorSpace: "srgb" }, [w, h]);
  bmp.close();
  return t;
}

/** How images are decoded here, for the checks' results. */
export async function imageDecoding(device: GPUDevice) {
  return { imageDecoderStraight: await decoderGivesStraight(), bitmapPremultiplies: await bitmapGivesPremultiplied(device) };
}

/** An image file as a mipmapped rgba8unorm texture (premultiplied), or null if it can't be decoded. */
export async function imageTexture(device: GPUDevice, blob: Blob): Promise<GPUTexture | null> {
  // The decoded image, straight if possible; `premultiplied` if the browser premultiplied it anyway.
  let straight: GPUTexture | null = null;
  let premultiplied = false;
  const type = await transparentType(blob);
  const decoded = type && (await decoderGivesStraight()) ? await decodeStraight(blob, type) : null;
  if (decoded) {
    straight = device.createTexture({ size: [decoded.width, decoded.height], format: "rgba8unorm",
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
    device.queue.writeTexture({ texture: straight }, decoded.data, { bytesPerRow: decoded.width * 4 }, [decoded.width, decoded.height]);
  } else {
    straight = await bitmapTexture(device, blob);
    if (!straight) return null;
    premultiplied = await bitmapGivesPremultiplied(device);
  }
  const w = straight.width, h = straight.height;
  const levels = Math.floor(Math.log2(Math.max(w, h))) + 1;
  const tex = device.createTexture({ size: [w, h], format: "rgba8unorm", mipLevelCount: levels,
    usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC | GPUTextureUsage.STORAGE_BINDING });

  if (!pipelines.has(device)) pipelines.set(device, (async () => {
    const module = device.createShaderModule({ code: await loadWGSL("mipmap.wgsl") });
    const make = (entryPoint: string, constants?: Record<string, number>) =>
      device.createComputePipeline({ layout: "auto", compute: { module, entryPoint, constants } });
    return { premultiply: make("premultiply"), copy: make("premultiply", { alreadyPremultiplied: 1 }),
             centre: make("mip_centre"), area: make("mip_area") };
  })());
  const pipes = await pipelines.get(device)!;
  // Metal's rule depends on the full size: even both ways, a centre sample at every level; else the area.
  const mip = w % 2 === 0 && h % 2 === 0 ? pipes.centre : pipes.area;
  const enc = device.createCommandEncoder();
  for (let l = 0; l < levels; l++) {
    const lw = Math.max(1, w >> l), lh = Math.max(1, h >> l);
    const pipe = l > 0 ? mip : premultiplied ? pipes.copy : pipes.premultiply;
    const pass = enc.beginComputePass();
    pass.setPipeline(pipe);
    pass.setBindGroup(0, device.createBindGroup({ layout: pipe.getBindGroupLayout(0), entries: [
      { binding: 0, resource: l === 0 ? straight.createView() : tex.createView({ baseMipLevel: l - 1, mipLevelCount: 1 }) },
      { binding: 1, resource: tex.createView({ baseMipLevel: l, mipLevelCount: 1 }) }] }));
    pass.dispatchWorkgroups(Math.ceil(lw / 8), Math.ceil(lh / 8));
    pass.end();
  }
  device.queue.submit([enc.finish()]);
  await device.queue.onSubmittedWorkDone();
  straight.destroy();
  return tex;
}

/**
 * Levels 0, 1, 0 (4×4, 2×2, 1×1): sampled at a lod's fraction, it gives the
 * hardware's weight for the next level. Kernels that emulate clamp_to_zero
 * declare it as `mipBlend` (see sample_clamp_to_zero in common.wgsl).
 */
export function mipBlendTexture(device: GPUDevice): GPUTexture {
  let t = blends.get(device);
  if (!t) {
    t = device.createTexture({ size: [4, 4], format: "rgba8unorm", mipLevelCount: 3,
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
    for (const [level, v] of [0, 255, 0].entries()) {
      const n = 4 >> level;
      device.queue.writeTexture({ texture: t, mipLevel: level }, new Uint8Array(n * n * 4).fill(v), { bytesPerRow: n * 4 }, [n, n]);
    }
    blends.set(device, t);
  }
  return t;
}
