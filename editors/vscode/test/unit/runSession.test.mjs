import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "node:test";
import { runTarget } from "../../out/project.js";
import { compileError, RunSession, runArgs } from "../../out/runSession.js";
import { fakeCli, withEnv } from "./helpers.mjs";

/** Drives a [RunSession] over the fake tools as the editor would, until it has ended and answered a stop. */
function drive({ stopAfter } = {}) {
  const sent = [];
  const problems = [];
  const log = [];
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
      },
    );
  });
  session.handle({ seq: 1, type: "request", command: "initialize", arguments: { supportsProgressReporting: true } });
  session.handle({ seq: 2, type: "request", command: "launch", arguments: {} });
  session.handle({ seq: 3, type: "request", command: "configurationDone" });
  return done.then(() => ({ sent, problems, log }));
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
