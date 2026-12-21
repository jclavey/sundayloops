// The tools' end of the protocol (MCPServer.swift, for the calls the relay
// passes on): one tools/call at a time, in the order they arrive, with
// progress notifications and cancellation. Over the socket a cancelled call
// still gets its reply, so the relay isn't left waiting; the relay drops it,
// as MCP asks. Claude's initialize and tools/list the relay answers itself; it
// asks for tools/list here too, to catch up with an app newer than it is.
//
// A failed create_project or open_project leaves the old project open. Claude
// often sends its next calls (add_layer, ...) in the same turn, before it can
// see the failure, and they would change the old project. So after one fails,
// a call from the same relay that arrived before that reply went out, or less
// than a second after (too soon to have read it), is ignored with the reason;
// each ignored call's reply counts the same way, so a whole turn's calls are.

import { relayTools } from "./specs";
import type { AssistantTools, ToolResult } from "./tools";

export type Send = (conn: number, line: string) => Promise<void>;

/** Tools that start afresh, or don't touch the open project: never ignored after a failed create or open. */
const independent = new Set(["create_project", "open_project", "list_layer_types", "list_palettes", "list_presets", "save_palette"]);
/** A call that arrives this soon after a reply was sent away was sent before Claude could read it. */
export const unreadMs = 1000;

export class AssistantServer {
  private queue: Promise<void> = Promise.resolve();
  /** Calls cancelled (or whose relay went away), by connection and id. */
  private cancelled = new Set<string>();
  /** Calls waiting or running, by connection and id. */
  private live = new Set<string>();
  /** By connection: the create or open that just failed, and when the last reply went out since. */
  private failed = new Map<number, { tool: string; why: string; replied: number }>();

  constructor(private readonly tools: AssistantTools, private readonly send: Send, private readonly now = () => performance.now()) {}

  /** A line from a relay. */
  receive(conn: number, line: string) {
    let msg: { id?: unknown; method?: string; params?: Record<string, unknown> };
    try { msg = JSON.parse(line); } catch { return this.reply(conn, error(null, -32700, "Parse error")); }
    const params = (msg.params ?? {}) as Record<string, unknown>;
    if (msg.method === "notifications/cancelled") {
      const key = keyOf(conn, params.requestId);
      if (this.live.has(key)) this.cancelled.add(key);
      return;
    }
    if (msg.id === undefined) return;
    const id = msg.id;
    // The app's tools exactly as in the relay's built-in copy, so an up-to-date relay sees no change.
    if (msg.method === "tools/list") return this.reply(conn, { jsonrpc: "2.0", id, result: { tools: appTools() } });
    if (msg.method !== "tools/call") return this.reply(conn, error(id, -32601, `Method not found: ${msg.method}`));
    const name = params.name, args = params.arguments ?? {};
    if (typeof name !== "string") return this.reply(conn, error(id, -32602, "tools/call needs a tool name"));
    if (typeof args !== "object" || args === null || Array.isArray(args)) return this.reply(conn, error(id, -32602, "arguments must be an object"));
    const token = (params._meta as { progressToken?: unknown } | undefined)?.progressToken;
    const key = keyOf(conn, id);
    const arrived = this.now();
    this.live.add(key);
    this.queue = this.queue.then(async () => {
      let result: ToolResult;
      const failed = this.failed.get(conn);
      if (failed && (independent.has(name) || arrived > failed.replied + unreadMs)) this.failed.delete(conn);
      if (this.cancelled.has(key)) result = { content: [{ type: "text", text: "Cancelled." }], isError: true };
      else if (this.failed.has(conn)) result = { content: [{ type: "text", text: ignored(name, failed!, this.tools.openNow()) }], isError: true };
      else {
        result = await this.tools.call(name, args as Record<string, unknown>, {
          progress: (fraction, message) => {
            if (token === undefined) return;
            void this.reply(conn, { jsonrpc: "2.0", method: "notifications/progress",
              params: { progressToken: token, progress: fraction, total: 1, ...(message ? { message } : {}) } });
          },
          isCancelled: () => this.cancelled.has(key),
        });
      }
      this.live.delete(key);
      this.cancelled.delete(key);
      if ((name === "create_project" || name === "open_project") && result.isError) {
        const why = result.content.find((c) => c.type === "text")?.text ?? "";
        this.failed.set(conn, { tool: name, why: why.split("\n")[0], replied: 0 });
      }
      await this.reply(conn, { jsonrpc: "2.0", id, result });
      const f = this.failed.get(conn);
      if (f) f.replied = this.now();
    });
  }

  /** A relay went away: its calls are cancelled. */
  closed(conn: number) {
    for (const key of this.live) if (key.startsWith(`${conn}:`)) this.cancelled.add(key);
  }

  /** Waits for the calls queued so far (tests). */
  idle() { return this.queue; }

  private reply(conn: number, msg: unknown) {
    return this.send(conn, JSON.stringify(msg)).catch(() => { /* the relay has gone */ });
  }
}

/** Why a call was ignored after a failed create or open. */
function ignored(name: string, failed: { tool: string; why: string }, open: string): string {
  return `Ignored: ${name} wasn't run, because the ${failed.tool} before it failed (${failed.why.replace(/[.\s]+$/, "")}) and this call was sent `
    + `before that could be seen. ${open} Nothing was changed. Deal with the ${failed.tool} first, then send this call again if it's still wanted.`;
}

let appToolList: unknown;
const appTools = () => (appToolList ??= (JSON.parse(relayTools()) as { tools: unknown }).tools);

const keyOf = (conn: number, id: unknown) => `${conn}:${JSON.stringify(id)}`;

const error = (id: unknown, code: number, message: string) => ({ jsonrpc: "2.0", id, error: { code, message } });
