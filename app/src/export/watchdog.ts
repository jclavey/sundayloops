// An export waits on the GPU (buffer maps, finished work) and on the encoder
// and decoder. After the computer sleeps, or a driver resets, any of those can
// stop answering without an error, and the export (and an assistant's call
// waiting on it) would wait for ever. A watchdog turns that into an error: it
// fails a wait when nothing has moved for a while, when the GPU device is lost,
// or when the export is cancelled.

export class ExportCancelled extends Error {}
/** Nothing moved for too long: the GPU or the encoder stopped answering (after sleep, say). */
export class ExportStalledError extends Error {}
/** The GPU device was lost part way (a driver reset, sleep, an external GPU unplugged). */
export class GpuLostError extends Error {}

export class Watchdog {
  private last = performance.now();
  private lost: string | null = null;
  private lostPromise: Promise<never> | null = null;

  /** Fails after `seconds` with no call to `alive`; also watches `device` for loss and `signal` for a cancel. */
  constructor(private what: string, private seconds: number, private signal?: AbortSignal, device?: GPUDevice) {
    if (device) {
      this.lostPromise = device.lost.then((info) => {
        this.lost = `${info.reason}: ${info.message}`;
        throw new GpuLostError(`The GPU device was lost during ${what} (${this.lost})`);
      });
      this.lostPromise.catch(() => {});
    }
  }

  /** Something moved: a frame came back, a chunk was encoded. */
  alive() { this.last = performance.now(); }

  /** Throws if cancelled, lost or stalled. */
  check() {
    if (this.signal?.aborted) throw new ExportCancelled();
    if (this.lost) throw new GpuLostError(`The GPU device was lost during ${this.what} (${this.lost})`);
    const idle = (performance.now() - this.last) / 1000;
    if (idle > this.seconds) throw new ExportStalledError(`${this.what} stopped: nothing for ${Math.round(idle)} s`);
  }

  /** Waits for `p`, unless the export is cancelled, the device lost or nothing moves for too long. */
  async wait<T>(p: Promise<T>): Promise<T> {
    this.check();
    let timer: ReturnType<typeof setInterval> | undefined;
    const watching = new Promise<never>((_, reject) => {
      timer = setInterval(() => { try { this.check(); } catch (e) { reject(e); } }, 250);
    });
    try {
      return await Promise.race(this.lostPromise ? [p, watching, this.lostPromise] : [p, watching]);
    } finally {
      clearInterval(timer);
    }
  }

  /** Waits until `ready` is true, checking as it goes. */
  async until(ready: () => boolean) {
    while (!ready()) {
      this.check();
      await new Promise((res) => setTimeout(res, 1));
    }
  }
}

/** Waits for `p` for at most `ms`, for tidying up after a failure (never throws). */
export async function settle(p: Promise<unknown>, ms: number): Promise<void> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  await Promise.race([p.catch(() => {}), new Promise((res) => { timer = setTimeout(res, ms); })]);
  clearTimeout(timer);
}
