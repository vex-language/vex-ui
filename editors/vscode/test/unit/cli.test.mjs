import assert from "node:assert/strict";
import { test } from "node:test";
import { CliProcess, parseJsonLine, runCli } from "../../out/cli.js";
import { fakeCli, withEnv } from "./helpers.mjs";

/** Runs the fake tools with [args] and collects everything they report. */
function collect(args, { stopOn } = {}) {
  return new Promise((resolve) => {
    const seen = { events: [], text: [], refused: undefined };
    const proc = new CliProcess(fakeCli, args, {}, {
      onEvent(event) {
        seen.events.push(event);
        if (stopOn && stopOn(event)) proc.stop();
      },
      onText(text, stream) {
        seen.text.push(`${stream}: ${text}`);
      },
      onProtocolError(message) {
        seen.refused = message;
      },
      onClose(code, signal) {
        resolve({ ...seen, code, signal });
      },
    });
  });
}

test("parses JSON object lines only", () => {
  assert.deepEqual(parseJsonLine(' {"a":1} '), { a: 1 });
  assert.equal(parseJsonLine("[1]"), undefined);
  assert.equal(parseJsonLine("{broken"), undefined);
  assert.equal(parseJsonLine("plain text"), undefined);
});

test("reads run events after the protocol header", async () => {
  const { events, text, code } = await collect(["run", "--device", "SIM-17", "--mode", "debug", "--json"]);
  assert.equal(code, 0);
  assert.deepEqual(
    events.map((e) => e.event),
    ["building", "installing", "launching", "launched", "log", "log", "log", "exited"],
  );
  assert.equal(events[3].pid, 4242);
  assert.deepEqual(
    events.filter((e) => e.event === "log").map((e) => [e.stream, e.text]),
    [
      ["stdout", "hello"],
      ["stderr", "warning"],
      ["oslog", "from the log"],
    ],
  );
  assert.ok(text.includes("stdout: not json"));
  assert.ok(text.includes("stderr: a note for people"));
});

test("refuses tools that speak another protocol", async () => {
  const result = await withEnv({ FAKE_CLI_PROTOCOL: "2" }, () => collect(["devices", "--json"]));
  assert.match(result.refused, /protocol 2/);
  assert.deepEqual(result.events, []);
});

test("refuses tools that report no protocol", async () => {
  const result = await withEnv({ FAKE_CLI_PROTOCOL: "none" }, () => collect(["devices", "--json"]));
  assert.match(result.refused, /didn't report a protocol version/);
});

test("stop sends SIGINT and the run ends with exited", async () => {
  const result = await withEnv({ FAKE_CLI_SCENARIO: "stay" }, () =>
    collect(["run", "--device", "SIM-17", "--json"], { stopOn: (e) => e.event === "log" && e.stream === "oslog" }),
  );
  const last = result.events.at(-1);
  assert.equal(last.event, "exited");
  assert.equal(last.stopped, true);
  assert.equal(result.code, 0);
  assert.equal(result.signal, null);
});

test("runCli collects boot progress and the exit code", async () => {
  const ok = await runCli(fakeCli, ["devices", "boot", "SIM-IPAD", "--json"], undefined);
  assert.equal(ok.code, 0);
  assert.deepEqual(ok.events.map((e) => [e.event, e.device.state]), [
    ["booting", "shutdown"],
    ["booted", "booted"],
  ]);
  const bad = await runCli(fakeCli, ["devices", "boot", "nope", "--json"], undefined);
  assert.equal(bad.code, 1);
  assert.equal(bad.events[0].message, "unknown device nope");
});

test("reports a command that can't start", async () => {
  const result = await runCli({ command: "/nonexistent/vex-ui", args: [] }, ["devices"], undefined);
  assert.equal(result.code, null);
  assert.match(result.error, /ENOENT/);
});
