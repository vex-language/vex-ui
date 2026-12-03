import { ChildProcess, spawn } from "node:child_process";
import { isHeaderOnly, protocolError } from "./protocol";

/** How to start the Vex UI tools: an executable and the arguments that come before the command. */
export interface CliCommand {
  command: string;
  args: string[];
}

/** Callbacks for the output of a [CliProcess]. */
export interface CliHandlers {
  /** Receives each JSON line after the protocol header. */
  onEvent?(event: Record<string, unknown>): void;
  /** Receives output that isn't JSON, from stdout or stderr. */
  onText?(text: string, stream: "stdout" | "stderr"): void;
  /** Receives why the tools can't be read; the process has been stopped. */
  onProtocolError?(message: string): void;
  /** Receives the exit of the process, or the error that kept it from starting. */
  onClose?(code: number | null, signal: NodeJS.Signals | null, error?: Error): void;
}

/** How long [CliProcess.stop] waits after SIGINT before killing the process. */
export const STOP_GRACE_MS = 5000;

/** A running command of the Vex UI tools, read one JSON line at a time. */
export class CliProcess {
  private readonly child: ChildProcess;
  private sawHeader = false;
  private refused = false;
  private closed = false;
  private killTimer: NodeJS.Timeout | undefined;

  constructor(cli: CliCommand, args: string[], options: { cwd?: string; env?: NodeJS.ProcessEnv }, private readonly handlers: CliHandlers) {
    this.child = spawn(cli.command, [...cli.args, ...args], {
      cwd: options.cwd,
      env: options.env ?? process.env,
      stdio: ["pipe", "pipe", "pipe"],
    });
    this.child.stdout?.setEncoding("utf8");
    this.child.stderr?.setEncoding("utf8");
    splitLines(this.child.stdout, (line) => this.line(line));
    splitLines(this.child.stderr, (line) => this.handlers.onText?.(line, "stderr"));
    let startError: Error | undefined;
    this.child.on("error", (err) => {
      startError = err;
      if (this.child.pid === undefined) this.close(null, null, err);
    });
    this.child.on("close", (code, signal) => this.close(code, signal, startError));
  }

  /** The process id, once started. */
  get pid(): number | undefined {
    return this.child.pid;
  }

  /** Reports whether the process is still running. */
  get running(): boolean {
    return !this.closed;
  }

  /** Writes [message] as one JSON line to the process's stdin. */
  send(message: Record<string, unknown>): void {
    if (!this.closed) this.child.stdin?.write(JSON.stringify(message) + "\n");
  }

  /** Sends SIGINT, which ends the app, and kills the process if it hasn't exited after [graceMs]. */
  stop(graceMs = STOP_GRACE_MS): void {
    if (this.closed) return;
    this.child.kill("SIGINT");
    this.killTimer ??= setTimeout(() => {
      if (!this.closed) this.child.kill("SIGKILL");
    }, graceMs);
  }

  private line(line: string): void {
    if (this.refused) return;
    const value = parseJsonLine(line);
    if (value === undefined) {
      if (line.trim() !== "") this.handlers.onText?.(line, "stdout");
      return;
    }
    if (!this.sawHeader) {
      this.sawHeader = true;
      const error = protocolError(value);
      if (error !== undefined) {
        this.refused = true;
        this.handlers.onProtocolError?.(error);
        this.child.kill("SIGTERM");
        return;
      }
      if (isHeaderOnly(value)) return;
    }
    this.handlers.onEvent?.(value);
  }

  private close(code: number | null, signal: NodeJS.Signals | null, error?: Error): void {
    if (this.closed) return;
    this.closed = true;
    if (this.killTimer) clearTimeout(this.killTimer);
    this.handlers.onClose?.(code, signal, error);
  }
}

/** Returns [line] parsed as a JSON object, or undefined when it isn't one. */
export function parseJsonLine(line: string): Record<string, unknown> | undefined {
  const text = line.trim();
  if (!text.startsWith("{")) return undefined;
  try {
    const value: unknown = JSON.parse(text);
    return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : undefined;
  } catch {
    return undefined;
  }
}

function splitLines(stream: NodeJS.ReadableStream | null, onLine: (line: string) => void): void {
  if (!stream) return;
  let buffer = "";
  stream.on("data", (chunk: string) => {
    buffer += chunk;
    let i: number;
    while ((i = buffer.indexOf("\n")) >= 0) {
      onLine(buffer.slice(0, i).replace(/\r$/, ""));
      buffer = buffer.slice(i + 1);
    }
  });
  stream.on("end", () => {
    if (buffer !== "") onLine(buffer);
    buffer = "";
  });
}

/** The outcome of a command run to completion with [runCli]. */
export interface CliResult {
  events: Record<string, unknown>[];
  code: number | null;
  error?: string;
}

/** Runs a command of the Vex UI tools to completion, passing each event to [onEvent] as it arrives. */
export function runCli(
  cli: CliCommand,
  args: string[],
  options: { cwd?: string; env?: NodeJS.ProcessEnv },
  onEvent?: (event: Record<string, unknown>) => void,
  onText?: (text: string) => void,
): Promise<CliResult> {
  return new Promise((resolve) => {
    const events: Record<string, unknown>[] = [];
    let refusal: string | undefined;
    new CliProcess(cli, args, options, {
      onEvent(event) {
        events.push(event);
        onEvent?.(event);
      },
      onText,
      onProtocolError(message) {
        refusal = message;
      },
      onClose(code, _signal, error) {
        resolve({ events, code, error: refusal ?? error?.message });
      },
    });
  });
}
