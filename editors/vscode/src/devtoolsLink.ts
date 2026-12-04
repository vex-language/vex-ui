import { DevToolsClient, DevToolsEndpoint, DevToolsError, DevToolsListener } from "./devtoolsClient";

/** How the panel's connection to the app stands. */
export type LinkState = "unavailable" | "connecting" | "connected" | "disconnected";

/** What a [DevToolsLink] reports. */
export interface LinkListener {
  /** The connection's state changed; [detail] says why when it failed. */
  onState(state: LinkState, detail?: string): void;
  /** The app sent an event. */
  onEvent(event: Record<string, unknown>): void;
  /** Request [id] of [method] got no answer within [ms]. */
  onTimeout?(method: string, id: number, ms: number): void;
  /** Request [id] of [method] was answered after it timed out, [ms] after it was sent. */
  onLateAnswer?(method: string, id: number, ms: number): void;
}

/** Makes the client for an endpoint; tests pass their own. */
export type ClientFactory = (endpoint: DevToolsEndpoint, listener: DevToolsListener) => DevToolsClient;

/** Returns whether a debug toolbar button can open DevTools for a run in [mode], and the tooltip that says why not. */
export function devtoolsAvailability(mode: string | undefined, endpoint: DevToolsEndpoint | undefined): { enabled: boolean; reason: string } {
  if (endpoint) return { enabled: true, reason: "Open DevTools" };
  if (mode !== undefined && mode !== "debug") return { enabled: false, reason: `DevTools needs a debug run; this is a ${mode} run` };
  return { enabled: false, reason: "DevTools opens once the app has started" };
}

/** Returns whether two endpoints name the same server. */
export function sameEndpoint(a: DevToolsEndpoint | undefined, b: DevToolsEndpoint | undefined): boolean {
  return a?.uri === b?.uri && a?.token === b?.token;
}

/**
 * The extension host's connection to the app the panel shows.
 *
 * It connects while the panel wants it and an endpoint is known, connects again when a restart or reload gives a
 * new endpoint, and subscribes the new connection to the streams the old one had.
 */
export class DevToolsLink {
  private endpoint: DevToolsEndpoint | undefined;
  private client: DevToolsClient | undefined;
  private wanted = false;
  private streams = new Set<string>();
  private generation = 0;
  state: LinkState = "unavailable";

  constructor(
    clientName: string,
    private readonly listener: LinkListener,
    private readonly factory: ClientFactory = (endpoint, l) => new DevToolsClient(endpoint, clientName, l),
  ) {}

  /** Where the app's server listens, when known. */
  get uri(): string | undefined {
    return this.endpoint?.uri;
  }

  /** `hello`'s result on the current connection. */
  get hello(): Record<string, unknown> | undefined {
    return this.client?.hello;
  }

  /** Sets where the app's server is, or that it has none, connecting again when it moved. */
  setEndpoint(endpoint: DevToolsEndpoint | undefined): void {
    if (sameEndpoint(endpoint, this.endpoint) && (this.client?.isOpen || !this.wanted)) return;
    this.endpoint = endpoint;
    this.drop();
    if (!endpoint) {
      this.setState("unavailable");
      return;
    }
    if (this.wanted) void this.connect();
    else this.setState("disconnected");
  }

  /** Connects, when an endpoint is known, and stays connected across new endpoints. */
  open(): void {
    this.wanted = true;
    if (this.endpoint && !this.client?.isOpen) void this.connect();
  }

  /** Closes the connection until [open] is called again. */
  close(): void {
    this.wanted = false;
    this.drop();
    this.setState(this.endpoint ? "disconnected" : "unavailable");
  }

  /** Sends [method] to the app. Subscriptions are remembered for the next connection. */
  async request(method: string, params: Record<string, unknown> = {}): Promise<Record<string, unknown>> {
    if (method === "subscribe" || method === "unsubscribe") {
      for (const s of Array.isArray(params.streams) ? (params.streams as string[]) : []) {
        if (method === "subscribe") this.streams.add(s);
        else this.streams.delete(s);
      }
    }
    if (!this.client?.isOpen) throw new DevToolsError("closed", "not connected to the app");
    return this.client.request(method, params);
  }

  private async connect(): Promise<void> {
    const endpoint = this.endpoint;
    if (!endpoint) return;
    const generation = ++this.generation;
    this.setState("connecting");
    const client = this.factory(endpoint, {
      onEvent: (e) => {
        if (generation === this.generation) this.listener.onEvent(e);
      },
      onTimeout: (method, id, ms) => {
        if (generation === this.generation) this.listener.onTimeout?.(method, id, ms);
      },
      onLateAnswer: (method, id, ms) => {
        if (generation === this.generation) this.listener.onLateAnswer?.(method, id, ms);
      },
      onClose: (error) => {
        if (generation !== this.generation) return;
        this.client = undefined;
        this.setState(this.endpoint ? "disconnected" : "unavailable", error?.message);
      },
    });
    this.client = client;
    try {
      await client.connect();
      if (generation !== this.generation) {
        client.close();
        return;
      }
      if (this.streams.size > 0) await client.request("subscribe", { streams: [...this.streams] });
      this.setState("connected");
    } catch (e) {
      if (generation !== this.generation) return;
      this.client = undefined;
      client.close();
      this.setState("disconnected", e instanceof Error ? e.message : String(e));
    }
  }

  private drop(): void {
    this.generation++;
    const old = this.client;
    this.client = undefined;
    old?.close();
  }

  private setState(state: LinkState, detail?: string): void {
    this.state = state;
    this.listener.onState(state, detail);
  }
}
