// Image textures as LoopRender's ImageTextures makes them on the Mac: decoded
// unpremultiplied as sRGB, premultiplied as Core Graphics does, and mipmapped
// as Metal's generateMipmaps does (mipmap.wgsl has the measured rules). Used
// by the renderer and by the spike's check renderer.

import { loadWGSL } from "./wgsl";

interface MipPipelines { premultiply: GPUComputePipeline; centre: GPUComputePipeline; area: GPUComputePipeline }
const pipelines = new WeakMap<GPUDevice, Promise<MipPipelines>>();
const blends = new WeakMap<GPUDevice, GPUTexture>();

/** An image file as a mipmapped rgba8unorm texture (premultiplied), or null if it can't be decoded. */
export async function imageTexture(device: GPUDevice, blob: Blob): Promise<GPUTexture | null> {
  let bmp: ImageBitmap;
  try { bmp = await createImageBitmap(blob, { premultiplyAlpha: "none", colorSpaceConversion: "default" }); } catch { return null; }
  const w = Math.min(bmp.width, 8192), h = Math.min(bmp.height, 8192);
  const levels = Math.floor(Math.log2(Math.max(w, h))) + 1;
  const tex = device.createTexture({ size: [w, h], format: "rgba8unorm", mipLevelCount: levels,
    usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_SRC | GPUTextureUsage.STORAGE_BINDING });
  // Uploaded as it is (unpremultiplied); the first pass premultiplies.
  const straight = device.createTexture({ size: [w, h], format: "rgba8unorm",
    usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.RENDER_ATTACHMENT });
  device.queue.copyExternalImageToTexture({ source: bmp }, { texture: straight, premultipliedAlpha: false, colorSpace: "srgb" }, [w, h]);
  bmp.close();

  if (!pipelines.has(device)) pipelines.set(device, (async () => {
    const module = device.createShaderModule({ code: await loadWGSL("mipmap.wgsl") });
    const make = (entryPoint: string) => device.createComputePipeline({ layout: "auto", compute: { module, entryPoint } });
    return { premultiply: make("premultiply"), centre: make("mip_centre"), area: make("mip_area") };
  })());
  const pipes = await pipelines.get(device)!;
  // Metal's rule depends on the full size: even both ways, a centre sample at every level; else the area.
  const mip = w % 2 === 0 && h % 2 === 0 ? pipes.centre : pipes.area;
  const enc = device.createCommandEncoder();
  for (let l = 0; l < levels; l++) {
    const lw = Math.max(1, w >> l), lh = Math.max(1, h >> l);
    const pipe = l === 0 ? pipes.premultiply : mip;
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
