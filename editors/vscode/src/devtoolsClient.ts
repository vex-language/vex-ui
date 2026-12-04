import * as net from "node:net";

/** The DevTools protocol version this extension speaks. */
export const DEVTOOLS_PROTOCOL = 1;

/** How long a request waits for its answer, in milliseconds. */
export const REQUEST_TIMEOUT_MS = 10000;

/** Where a run's DevTools server listens, from its `devtools` event. */
export interface DevToolsEndpoint {
  uri: string;
  token: string;
  protocol?: number;
}

/** A failed request: the server's error code and message. */
export class DevToolsError extends Error {
  constructor(
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

/** Returns the host and port of a `tcp://host:port` [uri], or undefined when it isn't one on this computer. */
export function parseEndpoint(uri: string): { host: string; port: number } | undefined {
  const m = /^tcp:\/\/(127\.0\.0\.1|localhost):(\d+)$/.exec(uri);
  if (!m) return undefined;
  const port = Number(m[2]);
  return port > 0 && port < 65536 ? { host: "127.0.0.1", port } : undefined;
}

/** Splits a stream of text into lines, keeping a partial line until it ends. */
export class LineSplitter {
  private rest = "";

  /** Returns the complete lines in [chunk], with what came before it. */
  push(chunk: string): string[] {
    const text = this.rest + chunk;
    const lines = text.split("\n");
    this.rest = lines.pop() ?? "";
    return lines.map((l) => (l.endsWith("\r") ? l.slice(0, -1) : l)).filter((l) => l !== "");
  }
}

interface Pending {
  resolve: (result: Record<string, unknown>) => void;
  reject: (error: Error) => void;
  method: string;
  sentAt: number;
  timer: NodeJS.Timeout;
}

/** What a [DevToolsClient] reports besides answers. */
export interface DevToolsListener {
  /** An event the app sent, such as `frames`. */
  onEvent?(event: Record<string, unknown>): void;
  /** The connection ended; [error] says why when it didn't end cleanly. */
  onClose?(error?: Error): void;
  /** Request [id] of [method] got no answer within [ms]; the connection stays open. */
  onTimeout?(method: string, id: number, ms: number): void;
  /** Request [id] of [method] was answered after it timed out, [ms] after it was sent. */
  onLateAnswer?(method: string, id: number, ms: number): void;
}

/**
 * A connection to an app's DevTools server: JSON lines over loopback TCP.
 *
 * [connect] sends `hello` with the run's token; requests then resolve with their results, and events go to the
 * listener. It never reconnects by itself.
 */
export class DevToolsClient {
  private socket: net.Socket | undefined;
  private readonly splitter = new LineSplitter();
  private readonly pending = new Map<number, Pending>();
  private readonly timedOut = new Map<number, { method: string; sentAt: number }>();
  private nextId = 1;
  private closed = false;
  /** `hello`'s result, once connected. */
  hello: Record<string, unknown> | undefined;

  constructor(
    private readonly endpoint: DevToolsEndpoint,
    private readonly clientName: string,
    private readonly listener: DevToolsListener = {},
    private readonly timeoutMs = REQUEST_TIMEOUT_MS,
  ) {}

  /** Connects and says hello; resolves with hello's result. */
  async connect(): Promise<Record<string, unknown>> {
    const where = parseEndpoint(this.endpoint.uri);
    if (!where) throw new DevToolsError("badEndpoint", `can't connect to ${this.endpoint.uri}`);
    await new Promise<void>((resolve, reject) => {
      const socket = net.createConnection({ host: where.host, port: where.port });
      this.socket = socket;
      socket.setEncoding("utf8");
      socket.setNoDelay(true);
      socket.once("connect", () => resolve());
      socket.once("error", (e) => {
        reject(e);
        this.finish(e);
      });
      socket.on("data", (chunk: string) => this.receive(chunk));
      socket.on("close", () => this.finish());
    });
    this.hello = await this.request("hello", { protocol: DEVTOOLS_PROTOCOL, token: this.endpoint.token, client: this.clientName });
    return this.hello;
  }

  /** Whether the connection is open. */
  get isOpen(): boolean {
    return this.socket !== undefined && !this.closed;
  }

  /** Sends [method] with [params] and resolves with its result. */
  request(method: string, params: Record<string, unknown> = {}): Promise<Record<string, unknown>> {
    if (!this.socket || this.closed) return Promise.reject(new DevToolsError("closed", "not connected"));
    const id = this.nextId++;
    const sentAt = Date.now();
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        this.timedOut.set(id, { method, sentAt });
        this.listener.onTimeout?.(method, id, this.timeoutMs);
        reject(new DevToolsError("timeout", `${method} (request ${id}) got no answer within ${this.timeoutMs} ms`));
      }, this.timeoutMs);
      this.pending.set(id, { resolve, reject, method, sentAt, timer });
      this.socket?.write(JSON.stringify({ id, method, params }) + "\n");
    });
  }

  /** Closes the connection. */
  close(): void {
    this.socket?.end();
    this.socket?.destroy();
    this.finish();
  }

  private receive(chunk: string): void {
    for (const line of this.splitter.push(chunk)) {
      let message: Record<string, unknown>;
      try {
        message = JSON.parse(line) as Record<string, unknown>;
      } catch {
        continue;
      }
      if (typeof message.event === "string") {
        this.listener.onEvent?.(message);
        continue;
      }
      const error = message.error as { code?: string; message?: string } | undefined;
      const id = typeof message.id === "number" ? message.id : undefined;
      const waiting = id !== undefined ? this.pending.get(id) : undefined;
      const late = id !== undefined ? this.timedOut.get(id) : undefined;
      if (late && id !== undefined) {
        this.timedOut.delete(id);
        this.listener.onLateAnswer?.(late.method, id, Date.now() - late.sentAt);
        continue;
      }
      if (!waiting) {
        // An error without an id ends the connection, as `busy` and `unauthorized` do.
        if (error) {
          const e = new DevToolsError(error.code ?? "error", error.message ?? error.code ?? "error");
          for (const p of this.pending.values()) p.reject(e);
          this.clearPending();
          this.finish(e);
        }
        continue;
      }
      this.pending.delete(id as number);
      clearTimeout(waiting.timer);
      if (error) waiting.reject(new DevToolsError(error.code ?? "error", error.message ?? error.code ?? "error"));
      else waiting.resolve((message.result as Record<string, unknown>) ?? {});
    }
  }

  private clearPending(): void {
    for (const p of this.pending.values()) clearTimeout(p.timer);
    this.pending.clear();
  }

  private finish(error?: Error): void {
    if (this.closed) return;
    this.closed = true;
    const e = error ?? new DevToolsError("closed", "the app closed the connection");
    for (const p of this.pending.values()) {
      clearTimeout(p.timer);
      p.reject(e);
    }
    this.pending.clear();
    this.socket?.destroy();
    this.listener.onClose?.(error);
  }
}
