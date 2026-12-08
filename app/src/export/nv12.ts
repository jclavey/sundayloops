// Frames as the encoder is given them: the stack rendered in 16-bit float,
// then our own dither and static grain, Rec. 709 video range, NV12 (output.wgsl's
// to_nv12). Shared by the export and the post-export quality check, which
// compares the decoded file against these.

import { buildScene } from "../core/scene";
import type { Project } from "../core/project";
import type { LoopPlan } from "../core/solver";
import type { AssetSource } from "../files/assets";
import { Renderer } from "../render/renderer";
import { loadWGSL } from "../render/wgsl";

export class Nv12Frames {
  readonly bytes: number;
  private binds = new Map<GPUTexture, GPUBindGroup>();

  private constructor(readonly renderer: Renderer, readonly width: number, readonly height: number,
    private pipe: GPUComputePipeline, readonly nv: GPUBuffer, private uni: GPUBuffer) {
    this.bytes = (width * height * 3) / 2;
  }

  /** Its own renderer, so the preview's targets aren't resized under it. */
  static async create(p: Project, plan: LoopPlan, assets: AssetSource, width: number, height: number, grain: number): Promise<Nv12Frames> {
    const r = await Renderer.create("rgba16float");
    await r.setScene(buildScene(p, plan), assets);
    const d = r.device;
    const module = d.createShaderModule({ code: await loadWGSL("output.wgsl") });
    const pipe = await d.createComputePipelineAsync({ layout: "auto", compute: { module, entryPoint: "to_nv12" } });
    const nv = d.createBuffer({ size: (width * height * 3) / 2, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
    const uni = d.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    const u = new DataView(new ArrayBuffer(32));
    u.setUint32(0, width, true); u.setUint32(4, height, true); u.setUint32(8, 0, true);   // static dither: frame 0's pattern
    u.setFloat32(12, 1, true); u.setFloat32(16, grain, true);
    d.queue.writeBuffer(uni, 0, u.buffer);
    return new Nv12Frames(r, width, height, pipe, nv, uni);
  }

  get device() { return this.renderer.device; }

  /** Encodes the frame at `phase` into `nv`. */
  encode(phase: number, enc: GPUCommandEncoder) {
    const tex = this.renderer.encode(phase, this.width, this.height, enc);
    if (!tex) throw new Error("There's nothing to draw");
    if (!this.binds.has(tex)) this.binds.set(tex, this.device.createBindGroup({ layout: this.pipe.getBindGroupLayout(0), entries: [
      { binding: 0, resource: tex.createView() }, { binding: 1, resource: { buffer: this.nv } }, { binding: 2, resource: { buffer: this.uni } }] }));
    const pass = enc.beginComputePass();
    pass.setPipeline(this.pipe);
    pass.setBindGroup(0, this.binds.get(tex)!);
    pass.dispatchWorkgroups(Math.ceil(this.width / 4 / 16), Math.ceil(this.height / 2 / 16));
    pass.end();
  }

  /** The luma plane of the frame at `phase`, read back. */
  async luma(phase: number): Promise<Uint8Array> {
    const size = this.width * this.height;
    const staging = this.device.createBuffer({ size, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const enc = this.device.createCommandEncoder();
    this.encode(phase, enc);
    enc.copyBufferToBuffer(this.nv, 0, staging, 0, size);
    this.device.queue.submit([enc.finish()]);
    await staging.mapAsync(GPUMapMode.READ);
    const out = new Uint8Array(staging.getMappedRange()).slice();
    staging.unmap();
    staging.destroy();
    return out;
  }

  release() {
    this.nv.destroy();
    this.uni.destroy();
    this.renderer.release();
  }
}
