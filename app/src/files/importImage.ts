// Importing an image into a project's assets (ImageAssets.importImage): images
// up to 4096 pixels on the longest side are copied unchanged; larger ones are
// scaled down here, in the page, and saved as PNG if they have transparency,
// otherwise JPEG. The name keeps the original's (cleaned) and adds a tag, so
// two imports of "star.png" never collide.

export const maxPixels = 4096;

export class ImportError extends Error {}

function sanitized(s: string): string {
  const cleaned = [...s].map((c) => (/[\p{L}\p{N} _\-()]/u.test(c) ? c : "_")).slice(0, 60).join("");
  return cleaned || "image";
}

export async function importImage(sourcePath: string, folder: string): Promise<string> {
  const { invoke } = await import("@tauri-apps/api/core");
  const file = sourcePath.split(/[\\/]/).pop()!;
  const dot = file.lastIndexOf(".");
  const ext = dot > 0 ? file.slice(dot + 1).toLowerCase() : "";
  const base = sanitized(dot > 0 ? file.slice(0, dot) : file);
  const tag = crypto.randomUUID().slice(0, 8).toLowerCase();
  const bytes = await invoke<ArrayBuffer>("read_file", { path: sourcePath });
  let bmp: ImageBitmap;
  try { bmp = await createImageBitmap(new Blob([bytes])); } catch {
    throw new ImportError(`${file} isn't an image this app can read.`);
  }
  let name: string, out: ArrayBuffer;
  if (Math.max(bmp.width, bmp.height) <= maxPixels) {
    name = `${base}-${tag}.${ext}`;
    out = bytes;
  } else {
    const s = maxPixels / Math.max(bmp.width, bmp.height);
    const w = Math.round(bmp.width * s), h = Math.round(bmp.height * s);
    const canvas = new OffscreenCanvas(w, h);
    const ctx = canvas.getContext("2d")!;
    ctx.imageSmoothingQuality = "high";
    ctx.drawImage(bmp, 0, 0, w, h);
    const alpha = ext !== "jpg" && ext !== "jpeg" && hasTransparency(ctx.getImageData(0, 0, w, h).data);
    const blob = await canvas.convertToBlob(alpha ? { type: "image/png" } : { type: "image/jpeg", quality: 0.92 });
    name = `${base}-${tag}.${alpha ? "png" : "jpg"}`;
    out = await blob.arrayBuffer();
  }
  bmp.close();
  await invoke("write_asset", out, { headers: { folder: encodeURIComponent(folder), name: encodeURIComponent(name) } });
  return name;
}

function hasTransparency(px: Uint8ClampedArray): boolean {
  for (let i = 3; i < px.length; i += 4) if (px[i] < 255) return true;
  return false;
}
