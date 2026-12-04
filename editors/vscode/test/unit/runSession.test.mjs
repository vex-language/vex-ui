import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "node:test";
import { runTarget } from "../../out/project.js";
import { compileError, reloadedMessage, RunSession, runArgs, seconds } from "../../out/runSession.js";
import { fakeCli, withEnv } from "./helpers.mjs";

/** Drives a [RunSession] over the fake tools as the editor would, until it has ended and answered a stop. */
function drive({ stopAfter, onEvent } = {}) {
  const sent = [];
  const problems = [];
  const log = [];
  const statuses = [];
  let session;
  const done = new Promise((resolve) => {
    session = new RunSession(
      { cli: fakeCli, cwd: appDir, deviceId: "SIM-17", deviceName: "iPhone 17 (iOS 26.4)", mode: "debug" },
      {
        send(message) {
          sent.push(message);
          const terminated = sent.some((m) => m.type === "event" && m.event === "terminated");
          const answered = !stopAfter || sent.some((m) => m.type === "response" && m.command === "disconnect");
          if (terminated && answered) resolve();
          if (onEvent && message.type === "event") onEvent(message, session);
          if (stopAfter && message.type === "event" && stopAfter(message)) {
            session.handle({ seq: 100, type: "request", command: "disconnect", arguments: {} });
          }
        },
        diagnostics(errors) {
          problems.push(errors);
        },
        log(line) {
          log.push(line);
        },
        status(value) {
          statuses.push(value);
        },
      },
    );
  });
  session.handle({ seq: 1, type: "request", command: "initialize", arguments: { supportsProgressReporting: true } });
  session.handle({ seq: 2, type: "request", command: "launch", arguments: {} });
  session.handle({ seq: 3, type: "request", command: "configurationDone" });
  return done.then(() => ({ sent, problems, log, statuses }));
}

const appDir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "vexui-app-")));
const events = (sent, name) => sent.filter((m) => m.type === "event" && m.event === name);
const outputs = (sent) => events(sent, "output").map((m) => [m.body.category, m.body.output.trimEnd()]);

test("builds the run command line", () => {
  assert.deepEqual(runArgs({ cli: fakeCli, cwd: "/", deviceId: "X", mode: "release", oslog: true, program: "app.vx" }), [
    "run", "--device", "X", "--mode", "release", "--oslog", "--json", "app.vx",
  ]);
  assert.deepEqual(runArgs({ cli: fakeCli, cwd: "/", deviceId: "X", mode: "debug" }), ["run", "--device", "X", "--mode", "debug", "--json"]);
});

test("runs a file's project, and a file outside any project by itself", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "vexui-"));
  fs.mkdirSync(path.join(root, "app", "lib"), { recursive: true });
  fs.writeFileSync(path.join(root, "app", "package.toml"), "[app]\n");
  fs.writeFileSync(path.join(root, "app", "lib", "main.vx"), "");
  fs.writeFileSync(path.join(root, "hello.vx"), "");
  assert.deepEqual(runTarget(path.join(root, "app"), "lib/main.vx"), { cwd: path.join(root, "app") });
  assert.deepEqual(runTarget(path.join(root, "app"), undefined), { cwd: path.join(root, "app") });
  assert.deepEqual(runTarget(root, "hello.vx"), { cwd: root, program: "hello.vx" });
});

test("answers initialize and launch, then maps events to output and progress", async () => {
  const { sent } = await drive();
  const responses = sent.filter((m) => m.type === "response");
  assert.deepEqual(responses.map((r) => [r.command, r.request_seq, r.success]), [
    ["initialize", 1, true],
    ["launch", 2, true],
    ["configurationDone", 3, true],
  ]);
  assert.equal(responses[0].body.supportsTerminateRequest, true);
  assert.equal(sent.find((m) => m.type === "event").event, "initialized");
  assert.deepEqual(outputs(sent), [
    ["console", "Running the app on iPhone 17 (iOS 26.4) (debug)"],
    ["console", "Building…"],
    ["console", "Installing…"],
    ["console", "Launching…"],
    ["console", "Launched com.example.app (pid 4242)"],
    ["stdout", "hello"],
    ["stderr", "warning"],
    ["console", "from the log"],
    ["console", "Exited (exit code 0)"],
  ]);
  assert.deepEqual(events(sent, "progressStart").map((e) => e.body.message), ["Building…"]);
  assert.deepEqual(events(sent, "progressUpdate").map((e) => e.body.message), ["Installing…", "Launching…"]);
  assert.equal(events(sent, "progressEnd").length, 1);
  assert.equal(events(sent, "process")[0].body.systemProcessId, 4242);
  assert.deepEqual(events(sent, "exited").map((e) => e.body.exitCode), [0]);
  assert.equal(events(sent, "terminated").length, 1);
  const seqs = sent.map((m) => m.seq);
  assert.deepEqual(seqs, [...seqs].sort((a, b) => a - b));
});

test("turns compile errors into problems and clickable output", async () => {
  const { sent, problems } = await withEnv({ FAKE_CLI_SCENARIO: "compile-error" }, () => drive());
  assert.deepEqual(problems.at(-1), [{ file: path.join(appDir, "lib", "main.vx"), line: 11, column: 4, message: "unknown name `cuont`" }]);
  assert.deepEqual(problems[0], [], "a launch clears the last run's problems");
  const located = events(sent, "output").find((m) => m.body.source);
  assert.equal(located.body.output, "lib/main.vx:12:5: error: unknown name `cuont`\n");
  assert.deepEqual([located.body.source.path, located.body.line, located.body.column], [path.join(appDir, "lib", "main.vx"), 12, 5]);
  assert.ok(outputs(sent).some(([c, o]) => c === "stderr" && o === "xcodebuild failed with exit code 65"));
  assert.ok(outputs(sent).some(([c, o]) => c === "stderr" && o === "** BUILD FAILED **"));
  assert.deepEqual(events(sent, "exited").map((e) => e.body.exitCode), [1]);
  assert.equal(events(sent, "terminated").length, 1);
});

test("stopping sends SIGINT and the session ends on exited", async () => {
  const { sent } = await withEnv({ FAKE_CLI_SCENARIO: "stay" }, () =>
    drive({ stopAfter: (m) => m.event === "output" && m.body.output === "from the log\n" }),
  );
  assert.deepEqual(outputs(sent).at(-1), ["console", "Stopped (SIGTERM)"]);
  const disconnect = sent.find((m) => m.type === "response" && m.command === "disconnect");
  assert.ok(disconnect, "disconnect is answered once the run has ended");
  assert.equal(events(sent, "terminated").length, 1);
});

test("the session ends when the device shuts down, saying so", async () => {
  const { sent } = await withEnv({ FAKE_CLI_SCENARIO: "shutdown" }, () => drive());
  assert.deepEqual(outputs(sent).at(-1), ["console", "Exited (device shut down)"]);
  assert.deepEqual(events(sent, "exited").map((e) => e.body.exitCode), [0]);
  assert.equal(events(sent, "terminated").length, 1);
});

test("a pause request is answered and said to be unsupported", async () => {
  let paused = false;
  const { sent } = await withEnv({ FAKE_CLI_SCENARIO: "stay" }, () =>
    drive({
      onEvent: (m, session) => {
        if (!paused && m.event === "output" && m.body.output === "from the log\n") {
          paused = true;
          session.handle({ seq: 50, type: "request", command: "pause", arguments: { threadId: 1 } });
        }
      },
      stopAfter: (m) => m.event === "output" && m.body.output.startsWith("Pausing"),
    }),
  );
  const response = sent.find((m) => m.type === "response" && m.command === "pause");
  assert.equal(response.success, true);
  assert.ok(outputs(sent).some(([c, o]) => c === "console" && o === "Pausing isn't supported for Vex UI apps yet."));
  assert.equal(events(sent, "stopped").length, 0);
});

test("refuses tools that speak another protocol", async () => {
  const { sent } = await withEnv({ FAKE_CLI_PROTOCOL: "3" }, () => drive());
  assert.ok(outputs(sent).some(([c, o]) => c === "stderr" && /protocol 3.*protocol 1/.test(o)));
  assert.equal(events(sent, "terminated").length, 1);
});

test("reads compile errors relative to the project", () => {
  assert.deepEqual(compileError({ event: "error", message: "m", file: "/abs/a.vx", line: 1, column: 1 }, "/app"), {
    file: "/abs/a.vx",
    line: 0,
    column: 0,
    message: "m",
  });
  assert.equal(compileError({ event: "error", message: "xcodebuild failed" }, "/app"), undefined);
});

test("reload requests go to the tools, and their events to the console, Problems and the status bar", async () => {
  let asked = 0;
  const { sent, problems, statuses } = await withEnv({ FAKE_CLI_SCENARIO: "reload" }, () =>
    drive({
      onEvent(message, session) {
        if (message.event === "output" && message.body.output === "from the log\n") {
          session.handle({ seq: 10, type: "request", command: "vexui.reload", arguments: { kind: "reload" } });
          asked++;
        }
        if (message.event === "output" && message.body.output.startsWith("Hot reload") && asked === 1) {
          session.handle({ seq: 11, type: "request", command: "restart", arguments: {} });
          asked++;
        }
      },
      stopAfter: (m) => m.event === "output" && m.body.output.startsWith("Restart failed"),
    }),
  );
  const initialize = sent.find((m) => m.type === "response" && m.command === "initialize");
  assert.equal(initialize.body.supportsRestartRequest, true);
  const lines = outputs(sent).map(([, o]) => o);
  assert.ok(lines.includes("Reloading…"));
  assert.ok(lines.includes("Hot reload in 1.24 s · kept 3, reset 1"));
  assert.ok(lines.includes("  reset Home.state 2: its type changed shape"));
  assert.ok(lines.includes("Restarting…"));
  assert.ok(lines.includes("lib/main.vx:3:9: error: unknown name `nope`"));
  assert.ok(lines.includes("Restart failed: 1 error. The app runs on unchanged."));
  assert.deepEqual(problems.at(-1), [{ file: path.join(appDir, "lib", "main.vx"), line: 2, column: 8, message: "unknown name `nope`" }]);
  assert.deepEqual(statuses.map((s) => s.state), ["reloading", "reloaded", "reloading", "failed"]);
  assert.equal(statuses[1].message, "Hot reload in 1.24 s · kept 3, reset 1");
  assert.ok(sent.some((m) => m.type === "response" && m.command === "vexui.reload"));
  assert.ok(events(sent, "process").some((e) => e.body.systemProcessId === 4243), "the restarted app's pid is reported");
});

test("without reload on launched, a request only says it isn't available", async () => {
  const { sent } = await withEnv({ FAKE_CLI_SCENARIO: "stay" }, () =>
    drive({
      onEvent(message, session) {
        if (message.event === "output" && message.body.output === "from the log\n") {
          session.handle({ seq: 10, type: "request", command: "vexui.reload", arguments: { kind: "restart" } });
        }
      },
      stopAfter: (m) => m.event === "output" && m.body.output.includes("aren't available"),
    }),
  );
  assert.ok(outputs(sent).some(([, o]) => o === "Hot reload and restart aren't available for this run."));
});

test("reloaded events read as reloads, restarts and restarts for reloads", () => {
  assert.equal(reloadedMessage({ kind: "reload", kept: 3, reset: [], ms: { total: 900 } }, "reload"), "Hot reload in 0.90 s · kept 3");
  assert.equal(reloadedMessage({ kind: "reload", kept: 1, reset: [{ view: "Home", field: "state 1", reason: "its type changed shape" }] }, "reload"), "Hot reload · kept 1, reset 1");
  assert.equal(reloadedMessage({ kind: "restart", fallback: "main changed", ms: { total: 1240 } }, "reload"), "Hot restart in 1.24 s: main changed");
  assert.equal(reloadedMessage({ kind: "restart", fallback: "ios/Runner.xcodeproj changed", ms: { total: 20500 } }, "restart"), "Restarted in 20.5 s: ios/Runner.xcodeproj changed");
  assert.equal(reloadedMessage({ kind: "restart" }, undefined), "Restarted");
  assert.equal(seconds(1240), "1.24 s");
});

test("the status bar shows progress, results and failures", async () => {
  const { statusText, debounce } = await import("../../out/reloadStatus.js");
  assert.equal(statusText({ state: "reloading", kind: "reload" }).text, "$(sync~spin) Reloading…");
  assert.equal(statusText({ state: "reloaded", message: "Hot restart in 1.24 s: main changed" }).text, "$(debug-restart) Hot restart in 1.24 s: main changed");
  assert.equal(statusText({ state: "reloaded", message: "Hot reload in 0.90 s · kept 3" }).text, "$(zap) Hot reload in 0.90 s · kept 3");
  assert.equal(statusText({ state: "failed", message: "Reload failed: 1 error" }).text, "$(error) Reload failed: 1 error");
  let calls = 0;
  const once = debounce(() => calls++, 20);
  once();
  once();
  once();
  await new Promise((resolve) => setTimeout(resolve, 60));
  assert.equal(calls, 1, "saves close together give one reload");
});
