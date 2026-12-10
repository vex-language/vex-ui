#!/usr/bin/env node
// Stands in for the Vex UI tools in tests, printing canned JSON lines.
// FAKE_CLI_PROTOCOL sets the protocol number; FAKE_CLI_SCENARIO picks what `run` prints.

const args = process.argv.slice(2);
const protocol = process.env.FAKE_CLI_PROTOCOL === "none" ? undefined : Number(process.env.FAKE_CLI_PROTOCOL ?? 1);
const scenario = process.env.FAKE_CLI_SCENARIO ?? "ok";
const out = (value) => process.stdout.write(JSON.stringify(value) + "\n");

const devices = [
  { id: "headless", name: "Headless", platform: "headless", kind: "simulator", state: "booted", osVersion: "" },
  { id: "SIM-17", name: "iPhone 17", platform: "ios", kind: "simulator", state: "booted", osVersion: "26.4", runtime: "com.apple.CoreSimulator.SimRuntime.iOS-26-4" },
  { id: "SIM-IPAD", name: "iPad Pro 11-inch (M5)", platform: "ios", kind: "simulator", state: "shutdown", osVersion: "26.4" },
  { id: "PHONE", name: "iPhone", platform: "ios", kind: "physical", state: "unavailable", osVersion: "18.7.9", reason: "not connected" },
  { id: "pixel_8", name: "pixel_8", platform: "android", kind: "emulator", state: "shutdown", osVersion: "" },
];

const command = args.filter((a) => !a.startsWith("--")).slice(0, 2).join(" ");
const header = { version: "0.1.0", command: command.startsWith("run") ? "run" : command };
out(protocol === undefined ? header : { protocol, ...header });

if (args[0] === "devices" && args[1] === "boot") {
  const device = devices.find((d) => d.id === args[2]);
  if (!device) {
    out({ event: "error", message: `unknown device ${args[2]}` });
    process.exitCode = 1;
  } else {
    out({ event: "booting", device });
    out({ event: "booted", device: { ...device, state: "booted" } });
  }
} else if (args[0] === "devices") {
  const watch = args.includes("--watch");
  for (const device of devices) out(watch ? { event: "added", device } : device);
  out({ event: "unavailable", platform: "android", reason: "adb not found" });
  if (watch) {
    out({ event: "changed", device: { ...devices[2], state: "booted" } });
    out({ event: "removed", device: devices[3] });
    process.on("SIGINT", () => process.exit(0));
    setInterval(() => {}, 1000);
  }
} else if (args[0] === "run") {
  run();
} else {
  out({ event: "error", message: `usage: ${args.join(" ")}` });
  process.exitCode = 2;
}

function run() {
  process.on("SIGINT", () => {
    out({ event: "exited", signal: "SIGTERM", stopped: true });
    process.exit(0);
  });
  if (scenario === "compile-error") {
    out({ event: "building", device: "SIM-17", configuration: "Debug" });
    out({ event: "diagnostic", severity: "error", message: "unknown name `cuont`", file: "lib/main.vx", line: 12, column: 5 });
    out({ event: "error", message: "xcodebuild failed with exit code 65", code: 1, source: "ui", details: "** BUILD FAILED **" });
    process.exitCode = 1;
    process.removeAllListeners("SIGINT");
    return;
  }
  out({ event: "building", device: "SIM-17", configuration: "Debug" });
  process.stdout.write("not json\n");
  process.stderr.write("a note for people\n");
  out({ event: "installing", path: "build/Runner.app" });
  out({ event: "launching", appId: "com.example.app" });
  out({ event: "launched", appId: "com.example.app", pid: 4242, ...(scenario === "reload" ? { reload: "restart" } : {}) });
  out({ event: "log", stream: "stdout", text: "hello", timestamp: "2026-12-03T15:12:42.118Z" });
  out({ event: "log", stream: "stderr", text: "warning", timestamp: "2026-12-03T15:12:42.119Z" });
  out({ event: "log", stream: "oslog", text: "from the log", timestamp: "2026-12-03T15:12:42.120Z" });
  if (scenario === "devtools") {
    out({ event: "devtools", uri: "tcp://127.0.0.1:53122", token: "0123456789abcdef0123456789abcdef", protocol: 1 });
    out({ event: "exited", code: 0, stopped: false });
    return;
  }
  if (scenario === "ok") {
    out({ event: "exited", code: 0, stopped: false });
    return;
  }
  if (scenario === "shutdown") {
    out({ event: "exited", stopped: false, reason: "device shut down" });
    return;
  }
  if (scenario === "reload") answerRequests();
  // "stay" and "reload": run until stopped, as an app does.
  setInterval(() => {}, 1000);
}

// Answers reload and restart requests on stdin: the first one restarts the
// app, the next one fails with a compile error.
function answerRequests() {
  let answered = 0;
  let buffer = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => {
    buffer += chunk;
    let i;
    while ((i = buffer.indexOf("\n")) >= 0) {
      const request = JSON.parse(buffer.slice(0, i));
      buffer = buffer.slice(i + 1);
      out({ event: "reloading", id: request.id, kind: request.command });
      if (answered++ === 0) {
        const reset = [{ view: "Home", field: "state 2", reason: "its type changed shape" }];
        out({ event: "reloaded", id: request.id, kind: request.command, ...(request.command === "reload" ? { kept: 3, reset } : {}), pid: 4243, ms: { compile: 600, swap: 4, total: 1240 } });
      } else {
        out({ event: "diagnostic", id: request.id, severity: "error", message: "unknown name `nope`", file: "lib/main.vx", line: 3, column: 9 });
        out({ event: "reloadFailed", id: request.id, reason: "compile", errors: 1 });
      }
    }
  });
}
