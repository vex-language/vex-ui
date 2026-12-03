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

/** Where a [RunSession] sends what it produces. */
export interface RunHost {
  /** Sends a message to the editor's debugger. */
  send(message: DapMessage): void;
  /** Replaces the compile errors shown in the editor. */
  diagnostics(errors: CompileError[]): void;
  /** Writes a line to the extension's log. */
  log(line: string): void;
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
        this.respond(message, { supportsConfigurationDoneRequest: true, supportsTerminateRequest: true });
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
        this.endProgress();
        this.output("console", `Launched ${event.appId ?? "the app"}${event.pid !== undefined ? ` (pid ${event.pid})` : ""}\n`);
        this.event("process", {
          name: event.appId ?? this.options.program ?? "app",
          systemProcessId: event.pid,
          isLocalProcess: false,
          startMethod: "launch",
        });
        return;
      case "log":
        this.output(event.stream === "stderr" ? "stderr" : event.stream === "oslog" ? "console" : "stdout", `${event.text}\n`);
        return;
      case "exited": {
        this.exited = true;
        this.endProgress();
        const how = event.stopped ? "Stopped" : "Exited";
        const detail = event.code !== undefined ? `exit code ${event.code}` : event.signal !== undefined ? event.signal : undefined;
        this.output("console", `${how}${detail ? ` (${detail})` : ""}\n`);
        this.event("exited", { exitCode: event.code ?? 0 });
        this.finish();
        return;
      }
      case "error":
        this.onError(event);
        return;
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
