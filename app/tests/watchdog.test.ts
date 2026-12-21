import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ExportCancelled, ExportStalledError, GpuLostError, settle, Watchdog } from "../src/export/watchdog";

const never = () => new Promise<never>(() => {});

describe("the export's watchdog", () => {
  beforeEach(() => { vi.useFakeTimers(); });
  afterEach(() => { vi.useRealTimers(); });

  it("lets a wait that finishes through", async () => {
    const dog = new Watchdog("The export", 30);
    await expect(dog.wait(Promise.resolve(7))).resolves.toBe(7);
  });

  it("fails a wait when nothing moves for too long", async () => {
    const dog = new Watchdog("The export", 30);
    const waiting = expect(dog.wait(never())).rejects.toBeInstanceOf(ExportStalledError);
    await vi.advanceTimersByTimeAsync(31_000);
    await waiting;
  });

  it("keeps waiting while something moves", async () => {
    const dog = new Watchdog("The export", 30);
    let done = false;
    const p = dog.wait(new Promise<string>((res) => setTimeout(() => res("ok"), 80_000))).finally(() => { done = true; });
    for (let t = 0; t < 70; t += 10) { await vi.advanceTimersByTimeAsync(10_000); dog.alive(); }
    expect(done).toBe(false);
    await vi.advanceTimersByTimeAsync(10_000);
    await expect(p).resolves.toBe("ok");
  });

  it("fails a wait when the GPU device is lost", async () => {
    let lose!: (info: { reason: string; message: string }) => void;
    const device = { lost: new Promise((res) => { lose = res; }) } as unknown as GPUDevice;
    const dog = new Watchdog("The export", 30, undefined, device);
    const waiting = expect(dog.wait(never())).rejects.toBeInstanceOf(GpuLostError);
    lose({ reason: "unknown", message: "the driver reset" });
    await waiting;
    expect(() => dog.check()).toThrow(GpuLostError);
  });

  it("fails a wait when cancelled", async () => {
    const abort = new AbortController();
    const dog = new Watchdog("The export", 30, abort.signal);
    const waiting = expect(dog.wait(never())).rejects.toBeInstanceOf(ExportCancelled);
    abort.abort();
    await vi.advanceTimersByTimeAsync(300);
    await waiting;
  });

  it("until stops when the queue never drains", async () => {
    const dog = new Watchdog("The export", 30);
    const waiting = expect(dog.until(() => false)).rejects.toBeInstanceOf(ExportStalledError);
    await vi.advanceTimersByTimeAsync(31_000);
    await waiting;
  });

  it("settle gives up quietly", async () => {
    const p = settle(never(), 2000);
    await vi.advanceTimersByTimeAsync(2000);
    await expect(p).resolves.toBeUndefined();
    await expect(settle(Promise.reject(new Error("x")), 2000)).resolves.toBeUndefined();
  });
});
