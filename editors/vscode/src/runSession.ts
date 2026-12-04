import * as path from "node:path";
import { CliCommand, CliProcess, STOP_GRACE_MS } from "./cli";
import type { RunEvent } from "./protocol";

/** A Debug Adapter Protocol message, as much of it as this adapter reads and writes. */
export interface DapMessage {
  seq: number;
  type: "request" | "response" | "event";
  command?: string;
  event?: string;
  request_seq?: number;
  success?: boolean;
  message?: string;
  arguments?: Record<string, unknown>;
  body?: Record<string, unknown>;
}

/** What a run of the app needs: the tools, where to run them and what to pass. */
export interface RunOptions {
  cli: CliCommand;
  cwd: string;
  env?: NodeJS.ProcessEnv;
  deviceId: string;
  deviceName?: string;
  mode: string;
  program?: string;
  oslog?: boolean;
}

/** A compile error from a `run` error event, with an absolute file path and 0-based position. */
export interface CompileError {
  file: string;
  line: number;
  column: number;
  message: string;
}

/** How a reload or restart is going, for the status bar. */
export type ReloadStatus =
  | { state: "reloading"; kind: ReloadKind }
  | { state: "reloaded"; message: string }
  | { state: "failed"; message: string };

/** What a reload request asks for: keep the app's state, or start it again. */
export type ReloadKind = "reload" | "restart";

/** What `launched` says the session can do: keep state, swap code, only restart, or nothing. */
export type ReloadSupport = "state" | "code" | "restart" | "none";

/** Where a [RunSession] sends what it produces. */
export interface RunHost {
  /** Sends a message to the editor's debugger. */
  send(message: DapMessage): void;
  /** Replaces the compile errors shown in the editor. */
  diagnostics(errors: CompileError[]): void;
  /** Writes a line to the extension's log. */
  log(line: string): void;
  /** Shows how a reload is going. */
  status?(status: ReloadStatus): void;
}

/** The custom debug request the extension's commands send to ask a session for a reload or restart. */
export const RELOAD_REQUEST = "vexui.reload";

/** The custom debug event that tells the extension where the app's DevTools server listens. */
export const DEVTOOLS_EVENT = "vexui.devtools";

/** The text shown when a reload had to restart the app, losing its state. */
export const RESTART_NOTE = "Hot restart";

/** Returns how long [ms] milliseconds is, as `0.7 s`. */
export function seconds(ms: number): string {
  return `${(ms / 1000).toFixed(ms < 10000 ? 2 : 1)} s`;
}

/** Returns the states a reload [event] started again, one `View.field: reason` line each. */
export function resetStates(event: Record<string, unknown>): string[] {
  if (!Array.isArray(event.reset)) return [];
  return event.reset.map((r: Record<string, unknown>) => `${r.view ?? "?"}.${r.field ?? "?"}: ${r.reason ?? "reset"}`);
}

/** Returns the line that reports a `reloaded` [event] answering a request of [asked]. */
export function reloadedMessage(event: Record<string, unknown>, asked: ReloadKind | undefined): string {
  const ms = typeof event.ms === "object" && event.ms !== null ? (event.ms as Record<string, unknown>).total : undefined;
  const took = typeof ms === "number" ? ` in ${seconds(ms)}` : "";
  const fallback = typeof event.fallback === "string" ? event.fallback : undefined;
  if (event.kind === "reload") {
    const kept = typeof event.kept === "number" ? ` · kept ${event.kept}` : "";
    const reset = resetStates(event).length;
    return `Hot reload${took}${kept}${reset > 0 ? `, reset ${reset}` : ""}`;
  }
  if (asked === "reload") return `${RESTART_NOTE}${took}${fallback ? `: ${fallback}` : ""}`;
  return `Restarted${took}${fallback ? `: ${fallback}` : ""}`;
}

/** Returns the compile error in [event], resolving its file against [cwd], or undefined if it names no file. */
export function compileError(event: Record<string, unknown>, cwd: string): CompileError | undefined {
  if (event.event !== "error" || typeof event.file !== "string" || event.file === "") return undefined;
  const line = typeof event.line === "number" && event.line > 0 ? event.line - 1 : 0;
  const column = typeof event.column === "number" && event.column > 0 ? event.column - 1 : 0;
  const message = typeof event.message === "string" ? event.message : "error";
  return { file: path.resolve(cwd, event.file), line, column, message };
}

/** Returns the arguments of the `run` command for [options]. */
export function runArgs(options: RunOptions): string[] {
  const args = ["run", "--device", options.deviceId, "--mode", options.mode];
  if (options.oslog) args.push("--oslog");
  args.push("--json");
  if (options.program) args.push(options.program);
  return args;
}

const steps: Record<string, string> = {
  building: "Building…",
  booting: "Booting…",
  booted: "Booted",
  installing: "Installing…",
  launching: "Launching…",
};

/**
 * A debug session that runs the app with the tools' `run` command.
 *
 * It answers the editor's requests, turns `run` events into Debug Console output, progress and
 * compile errors, sends SIGINT when the session is stopped, and ends when the app has exited.
 */
export class RunSession {
  private seq = 1;
  private proc: CliProcess | undefined;
  private progress = false;
  private canReportProgress = false;
  private terminated = false;
  private exited = false;
  private failed = false;
  private readonly errors: CompileError[] = [];
  private reloadErrors: CompileError[] = [];
  private nextReload = 1;
  private readonly asked = new Map<number, ReloadKind>();
  private support: ReloadSupport = "none";
  private readonly closed: Promise<void>;
  private close!: () => void;

  constructor(
    private readonly options: RunOptions,
    private readonly host: RunHost,
  ) {
    this.closed = new Promise((resolve) => (this.close = resolve));
  }

  /** Handles one message from the editor. */
  handle(message: DapMessage): void {
    if (message.type !== "request") return;
    switch (message.command) {
      case "initialize":
        this.canReportProgress = message.arguments?.supportsProgressReporting === true;
        this.respond(message, { supportsConfigurationDoneRequest: true, supportsTerminateRequest: true, supportsRestartRequest: true });
        this.event("initialized");
        return;
      case "launch":
        this.launch(message);
        return;
      case "threads":
        this.respond(message, { threads: [] });
        return;
      case "setBreakpoints": {
        const wanted = Array.isArray(message.arguments?.breakpoints) ? (message.arguments.breakpoints as unknown[]) : [];
        this.respond(message, {
          breakpoints: wanted.map(() => ({ verified: false, message: "Breakpoints aren't supported in Vex UI apps yet." })),
        });
        return;
      }
      case "restart":
        this.reload("restart");
        this.respond(message);
        return;
      case RELOAD_REQUEST:
        this.reload(message.arguments?.kind === "restart" ? "restart" : "reload");
        this.respond(message);
        return;
      case "pause":
        this.output("console", "Pausing isn't supported for Vex UI apps yet.\n");
        this.respond(message);
        return;
      case "terminate":
        this.stop();
        this.respond(message);
        return;
      case "disconnect":
        this.stop();
        void Promise.race([this.closed, delay(STOP_GRACE_MS + 1000)]).then(() => {
          this.proc?.stop(0);
          this.respond(message);
          this.finish();
        });
        return;
      default:
        this.respond(message);
    }
  }

  /** What the running app can do on a reload, from `launched`. */
  get reloadSupport(): ReloadSupport {
    return this.support;
  }

  /**
   * Asks the tools to reload or restart the app, as [kind] says.
   *
   * Before the app has launched, or where the device can't, it says why in the Debug Console instead.
   */
  reload(kind: ReloadKind): void {
    if (!this.proc?.running || this.exited) return;
    if (this.support === "none") {
      this.output("console", "Hot reload and restart aren't available for this run.\n");
      return;
    }
    const id = this.nextReload++;
    this.asked.set(id, kind);
    this.proc.send({ command: kind, id });
  }

  /** Stops the app with SIGINT; the session ends once the tools report that it exited. */
  stop(): void {
    if (!this.proc?.running) this.close();
    else if (!this.exited) this.proc.stop();
  }

  private launch(request: DapMessage): void {
    this.host.diagnostics([]);
    const args = runArgs(this.options);
    const command = [this.options.cli.command, ...this.options.cli.args, ...args].join(" ");
    this.host.log(`Running: ${command}`);
    const where = this.options.deviceName ?? this.options.deviceId;
    this.output("console", `Running ${this.options.program ?? "the app"} on ${where} (${this.options.mode})\n`);
    this.proc = new CliProcess(this.options.cli, args, { cwd: this.options.cwd, env: this.options.env }, {
      onEvent: (event) => this.onEvent(event as unknown as RunEvent & Record<string, unknown>),
      onText: (text, stream) => this.host.log(`run ${stream}: ${text}`),
      onProtocolError: (message) => {
        this.failed = true;
        this.host.log(message);
        this.output("stderr", `Vex UI: ${message}\n`);
      },
      onClose: (code, signal, error) => this.onClose(code, signal, error),
    });
    this.respond(request);
  }

  private onEvent(event: RunEvent & Record<string, unknown>): void {
    switch (event.event) {
      case "building":
        if (typeof event.text === "string") {
          this.output("console", event.text + "\n");
          return;
        }
        this.step(event.event);
        return;
      case "booting":
      case "booted":
      case "installing":
      case "launching":
        this.step(event.event);
        return;
      case "launched":
        this.support = (["state", "code", "restart"] as const).find((v) => v === event.reload) ?? "none";
        this.endProgress();
        this.output("console", `Launched ${event.appId ?? "the app"}${event.pid !== undefined ? ` (pid ${event.pid})` : ""}\n`);
        this.event("process", {
          name: event.appId ?? this.options.program ?? "app",
          systemProcessId: event.pid,
          isLocalProcess: false,
          startMethod: "launch",
        });
        return;
      case "devtools":
        if (typeof event.uri === "string" && typeof event.token === "string") {
          this.event(DEVTOOLS_EVENT, { uri: event.uri, token: event.token, protocol: event.protocol });
        }
        return;
      case "log":
        this.output(event.stream === "stderr" ? "stderr" : event.stream === "oslog" ? "console" : "stdout", `${event.text}\n`);
        return;
      case "exited": {
        this.exited = true;
        this.endProgress();
        const how = event.stopped ? "Stopped" : "Exited";
        const detail =
          event.code !== undefined
            ? `exit code ${event.code}`
            : event.signal !== undefined
              ? event.signal
              : typeof event.reason === "string"
                ? event.reason
                : undefined;
        this.output("console", `${how}${detail ? ` (${detail})` : ""}\n`);
        this.event("exited", { exitCode: event.code ?? 0 });
        this.finish();
        return;
      }
      case "error":
        this.onError(event);
        return;
      case "reloading":
      case "diagnostic":
      case "reloadFailed":
      case "reloaded":
        this.onReload(event);
        return;
    }
  }

  private onReload(event: Record<string, unknown>): void {
    const id = typeof event.id === "number" ? event.id : undefined;
    const asked = id !== undefined ? this.asked.get(id) : undefined;
    switch (event.event) {
      case "reloading": {
        const kind: ReloadKind = event.kind === "restart" ? "restart" : "reload";
        this.reloadErrors = [];
        this.output("console", kind === "restart" ? "Restarting…\n" : "Reloading…\n");
        this.host.status?.({ state: "reloading", kind });
        return;
      }
      case "diagnostic": {
        const error = compileError({ ...event, event: "error" }, this.options.cwd);
        if (!error) return;
        this.reloadErrors.push(error);
        this.host.diagnostics([...this.reloadErrors]);
        this.output("stderr", `${path.relative(this.options.cwd, error.file)}:${error.line + 1}:${error.column + 1}: error: ${error.message}\n`, {
          source: { name: path.basename(error.file), path: error.file },
          line: error.line + 1,
          column: error.column + 1,
        });
        return;
      }
      case "reloadFailed": {
        if (id !== undefined) this.asked.delete(id);
        const n = typeof event.errors === "number" ? event.errors : 0;
        const why = n > 0 ? `${n} error${n === 1 ? "" : "s"}` : typeof event.message === "string" ? event.message : String(event.reason ?? "failed");
        const message = `${asked === "restart" ? "Restart" : "Reload"} failed: ${why}`;
        this.output("stderr", `${message}. The app runs on unchanged.\n`);
        this.host.status?.({ state: "failed", message });
        return;
      }
      case "reloaded": {
        if (id !== undefined) this.asked.delete(id);
        this.reloadErrors = [];
        this.host.diagnostics([]);
        const message = reloadedMessage(event, asked);
        this.output("console", `${message}\n`);
        for (const line of resetStates(event)) this.output("console", `  reset ${line}\n`);
        this.host.status?.({ state: "reloaded", message });
        if (typeof event.pid === "number") {
          this.event("process", { name: this.options.program ?? "app", systemProcessId: event.pid, isLocalProcess: false, startMethod: "launch" });
        }
        return;
      }
    }
  }

  private onError(event: Record<string, unknown>): void {
    this.failed = true;
    this.endProgress();
    const message = typeof event.message === "string" ? event.message : "the run failed";
    const error = compileError(event, this.options.cwd);
    if (error) {
      this.errors.push(error);
      this.host.diagnostics([...this.errors]);
      this.output("stderr", `${path.relative(this.options.cwd, error.file)}:${error.line + 1}:${error.column + 1}: error: ${message}\n`, {
        source: { name: path.basename(error.file), path: error.file },
        line: error.line + 1,
        column: error.column + 1,
      });
      return;
    }
    this.output("stderr", `${message}\n`);
    if (typeof event.details === "string" && event.details !== "") this.output("stderr", `${event.details}\n`);
  }

  private onClose(code: number | null, signal: NodeJS.Signals | null, error?: Error): void {
    this.endProgress();
    if (error) {
      this.output("stderr", `Vex UI: couldn't start the Vex UI tools (${this.options.cli.command}): ${error.message}\n`);
    } else if (!this.exited && !this.failed && code !== 0) {
      this.output("stderr", `Vex UI: the run ended without the app exiting (${signal ?? `exit code ${code}`}).\n`);
    }
    if (!this.exited) this.event("exited", { exitCode: code ?? 1 });
    this.close();
    this.finish();
  }

  private step(event: string): void {
    const message = steps[event] ?? event;
    this.output("console", message + "\n");
    if (!this.canReportProgress) return;
    if (this.progress) {
      this.event("progressUpdate", { progressId: "vexui.run", message });
    } else {
      this.progress = true;
      this.event("progressStart", { progressId: "vexui.run", title: "Vex UI", message, cancellable: false });
    }
  }

  private endProgress(): void {
    if (!this.progress) return;
    this.progress = false;
    this.event("progressEnd", { progressId: "vexui.run" });
  }

  private finish(): void {
    if (this.terminated) return;
    this.terminated = true;
    this.event("terminated");
  }

  private output(category: "console" | "stdout" | "stderr", output: string, extra: Record<string, unknown> = {}): void {
    this.event("output", { category, output, ...extra });
  }

  private event(event: string, body?: Record<string, unknown>): void {
    this.host.send({ seq: this.seq++, type: "event", event, body });
  }

  private respond(request: DapMessage, body?: Record<string, unknown>): void {
    this.host.send({ seq: this.seq++, type: "response", request_seq: request.seq, command: request.command, success: true, body });
  }
}

function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms).unref());
}
