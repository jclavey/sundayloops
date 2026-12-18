// The tools' end of the protocol (MCPServer.swift, for the calls the relay
// passes on): one tools/call at a time, in the order they arrive, with
// progress notifications and cancellation. Over the socket a cancelled call
// still gets its reply, so the relay isn't left waiting; the relay drops it,
// as MCP asks. Claude's initialize and tools/list the relay answers itself; it
// asks for tools/list here too, to catch up with an app newer than it is.

import { relayTools } from "./specs";
import type { AssistantTools, ToolResult } from "./tools";

export type Send = (conn: number, line: string) => Promise<void>;

export class AssistantServer {
  private queue: Promise<void> = Promise.resolve();
  /** Calls cancelled (or whose relay went away), by connection and id. */
  private cancelled = new Set<string>();
  /** Calls waiting or running, by connection and id. */
  private live = new Set<string>();

  constructor(private readonly tools: AssistantTools, private readonly send: Send) {}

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
    this.live.add(key);
    this.queue = this.queue.then(async () => {
      let result: ToolResult;
      if (this.cancelled.has(key)) result = { content: [{ type: "text", text: "Cancelled." }], isError: true };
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
      await this.reply(conn, { jsonrpc: "2.0", id, result });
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

let appToolList: unknown;
const appTools = () => (appToolList ??= (JSON.parse(relayTools()) as { tools: unknown }).tools);

const keyOf = (conn: number, id: unknown) => `${conn}:${JSON.stringify(id)}`;

const error = (id: unknown, code: number, message: string) => ({ jsonrpc: "2.0", id, error: { code, message } });
